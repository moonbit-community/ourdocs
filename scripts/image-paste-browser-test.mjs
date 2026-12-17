import { writeEditorCss } from './editor-css.mjs';
import assert from 'node:assert/strict';
import {spawn, spawnSync} from 'node:child_process';
import {once} from 'node:events';
import {mkdir, mkdtemp, copyFile, writeFile} from 'node:fs/promises';
import {join, resolve} from 'node:path';
import {chromium, request} from 'playwright';
import {syntaxAssets} from './syntax-assets.mjs';
import {shellAssets} from './shell-assets.mjs';
import {chooseBlockType,openBlockActions,selectWholeTable} from './editor-test-actions.mjs';
import {testPng,pngPixelSamples,webpFixtures} from './image-test-fixtures.mjs';
import {stopChildServer, closeBrowser} from './browser-test-cleanup.mjs';

const root=resolve(import.meta.dirname,'..');
await mkdir(join(root,'.preview'),{recursive:true});
const directory=await mkdtemp(join(root,'.preview/image-paste-'));
const assets=join(directory,'public');await mkdir(assets);
await syntaxAssets(assets);
for(const file of ['index.html','styles.css','favicon.svg','offline-worker.js'])await copyFile(join(root,'frontend/public',file),join(assets,file));
await writeEditorCss(root, assets);
await copyFile(join(root,'_build/js/release/build/ourdocs/frontend/main/main.js'),join(assets,'app.js'));
await shellAssets(assets);
const port=process.env.OURDOCS_IMAGE_PORT||'4563',baseURL='http://127.0.0.1:'+port;
const env={...process.env,OURDOCS_DB:join(directory,'data.sqlite'),OURDOCS_ASSETS:assets,OURDOCS_PORT:port,OURDOCS_ORIGIN:baseURL};
for(const [name,tool]of [['OURDOCS_FFMPEG','ffmpeg'],['OURDOCS_FFPROBE','ffprobe']]){const found=spawnSync('which',[tool],{encoding:'utf8'});if(!env[name]){assert.equal(found.status,0,`${tool} is required`);env[name]=found.stdout.trim();}}
const seed=spawnSync(join(root,'_build/native/release/build/ourdocs/backend/seed/seed.exe'),[],{env,encoding:'utf8'});assert.equal(seed.status,0,seed.stderr);
const sample=testPng();
const file=join(directory,'diagram.png');await writeFile(file,sample);
let server,log='';
async function start(){server=spawn(join(root,'_build/native/release/build/ourdocs/backend/server/server.exe'),[],{env,stdio:['ignore','pipe','pipe']});for(const stream of [server.stdout,server.stderr])stream.on('data',data=>{log+=data;});for(let i=0;i<100;i++){if(server.exitCode!==null)throw new Error(log);try{if((await fetch(baseURL+'/api/health')).ok)return;}catch{}await new Promise(r=>setTimeout(r,50));}throw new Error('Server not ready: '+log);}
const browser=await chromium.launch({headless:true,...(process.env.PLAYWRIGHT_CHANNEL?{channel:process.env.PLAYWRIGHT_CHANNEL}:{})});
const contexts=[],errors=[],network=[];let assertions=0;
const check=(condition,message)=>{assert.ok(condition,message);assertions++;};
const surface=page=>page.locator('.blocks-surface');
async function saved(page){await page.locator('[data-connection-status="connected"]').waitFor({ state: 'attached' });await page.locator('[data-save-status="saved"]').waitFor({ state: 'attached' });}
async function open(username){const context=await browser.newContext({viewport:{width:1440,height:1000},reducedMotion:'reduce'});contexts.push(context);if(process.env.OURDOCS_FORCE_FALLBACK==='1')await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));const page=await context.newPage();page.on('pageerror',error=>errors.push(error.stack||error.message));page.on('response',async response=>{if(response.url().includes('/attachment'))network.push({path:new URL(response.url()).pathname,status:response.status(),body:response.request().resourceType()==='image'?'<image bytes>':await response.text().catch(()=>'<unavailable>')});});page.on('requestfailed',req=>network.push({path:new URL(req.url()).pathname,error:req.failure()}));await page.goto(baseURL+'/documents/welcome');await page.getByLabel('Username or email',{exact:true}).fill(username);await page.getByLabel('Password',{exact:true}).fill('Ourdocs123!');await page.getByRole('button',{name:'Sign in',exact:true}).click();await surface(page).waitFor();await saved(page);return page;}
async function insertImage(page){const chooser=page.waitForEvent('filechooser');await chooseBlockType(page,'image');await(await chooser).setFiles(file);await page.locator('[data-image-attachment]').last().waitFor();}
async function ready(page,id){await page.locator(`[data-image-attachment="${id}"]`).scrollIntoViewIfNeeded();await page.locator(`[data-image-attachment="${id}"][data-image-status="ready"]`).waitFor();await page.waitForFunction(id=>{const img=document.querySelector(`[data-image-attachment="${id}"] img`);return img?.complete&&img.naturalWidth>0;},id);}
async function imageAction(page,id,action){const blockId=await page.locator(`[data-image-attachment="${id}"]`).getAttribute('data-block-id');await openBlockActions(page,blockId);await page.locator(`[data-command-id="${action}"]`).click();await page.locator('[data-command-menu]').waitFor({state:'hidden'});}
async function imageGeometry(page,id){return page.locator(`[data-image-attachment="${id}"]`).evaluate(el=>{const r=el.getBoundingClientRect();return {width:r.width,height:r.height,nextTop:el.nextElementSibling?.getBoundingClientRect().top,top:r.top};});}
function correctRatio(box,width,height){return Math.abs(box.height-box.width*height/width)<1;}
try{
 await start();const alice=await open('alice'),charlie=await open('charlie');
 const state=()=>surface(alice).evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state);
 async function select(start,end=start){await surface(alice).evaluate((el,{start,end})=>{el.focus({preventScroll:true});document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).callback(JSON.stringify({kind:'select',start:0,end:0,text:'',anchor:start,focus:end}));},{start,end});}
 async function replace(text){await surface(alice).focus();await alice.keyboard.press('ControlOrMeta+a');await alice.keyboard.insertText(text);await saved(alice);}
 async function pasteFiles(names=['pasted.png'],extra={}){
  await surface(alice).evaluate((el,{bytes,names,extra})=>{const data=new DataTransfer();for(const name of names)data.items.add(new File([Uint8Array.from(bytes)],name,{type:'image/png'}));for(const [type,value]of Object.entries(extra))data.setData(type,value);el.dispatchEvent(new ClipboardEvent('paste',{bubbles:true,cancelable:true,clipboardData:data}));},{bytes:[...sample],names,extra});
 }
 async function copiedImageHtml(){
  const deadline=Date.now()+8000;
  while(Date.now()<deadline){
   const result=await alice.evaluate(async()=>{
    try{
     for(const item of await navigator.clipboard.read()){
      if(item.types.includes('text/html'))return(await item.getType('text/html')).text();
     }
    }catch(error){if(error.name!=='InvalidStateError')throw error;}
    return '';
   });
   if(result.includes('data:image/png;base64,'))return result;
   await new Promise(resolve=>setTimeout(resolve,30));
  }
  assert.fail('Timed out waiting for exported image bytes');
 }
 await alice.addInitScript(()=>{window.__releasedImageUrls=[];const release=URL.revokeObjectURL;URL.revokeObjectURL=url=>{window.__releasedImageUrls.push(url);return release.call(URL,url);};});
 await alice.reload();await surface(alice).waitFor();await saved(alice);
 await replace('Prefix suffix');await select(7);
 let releaseReservation;const reservationHeld=new Promise(resolve=>releaseReservation=resolve);
 await alice.route('**/attachments',async route=>{if(route.request().method()==='POST')await reservationHeld;await route.continue();});
 let releaseUpload;const held=new Promise(resolve=>releaseUpload=resolve);
 await alice.route('**/attachments/*/content',async route=>{if(route.request().method()==='PUT')await held;await route.continue();});
 await pasteFiles();
 const placeholder=surface(alice).locator('[data-image-attachment]');await placeholder.waitFor();
 const id=await placeholder.getAttribute('data-image-attachment'),block=await placeholder.getAttribute('data-block-id');
 check(await alice.locator('.image-upload-notice').count()===0,'pasting starts image work inside the image block');
 await saved(alice);
 await charlie.locator('[data-image-attachment="'+id+'"]').waitFor();
 check(await charlie.locator('[data-image-attachment="'+id+'"] img').count()===0,'a collaborator sees the saved placeholder before reservation');
 const accessBeforeReservation = await charlie.request.post(baseURL+'/api/documents/welcome/attachment-access', {
  headers: {'X-Ourdocs-Request': '1'}, data: {attachment_ids: [id], representation: 'image'},
 });
 const pendingAccess = (await accessBeforeReservation.json()).attachments?.[id];
 const metadataBeforeReservation = await charlie.request.get(baseURL+'/api/documents/welcome/attachments/'+id);
 check(accessBeforeReservation.ok() && pendingAccess?.error?.status===409 && !pendingAccess.access &&
  metadataBeforeReservation.ok() && (await metadataBeforeReservation.json()).status==='pending',
  'older collaborators keep polling a placeholder before reservation without receiving attachment access');
 const wrongDocument = await alice.request.get(baseURL+'/api/documents/product-notes/attachments/'+id);
 const outsider = await request.newContext({baseURL, extraHTTPHeaders: {'X-Ourdocs-Request': '1'}});
 try {
  assert.ok((await outsider.post('/api/login', {data: {username: 'bob', password: 'Ourdocs123!'}})).ok());
  const outsiderMetadata = await outsider.get('/api/documents/welcome/attachments/'+id);
  const outsiderAccess = await outsider.post('/api/documents/welcome/attachment-access', {
   data: {attachment_ids: [id], representation: 'image'},
  });
  check(outsiderMetadata.status()===404 && outsiderAccess.status()===404 && wrongDocument.status()===404,
   'unreserved clipboard images still require the correct document and membership');
 } finally {
  await outsider.dispose();
 }
 releaseReservation();
 const uploading=alice.locator('[data-image-status=uploading]');await uploading.waitFor();
 await alice.waitForFunction(id=>{const i=document.querySelector('[data-image-attachment="'+id+'"] img');return i?.complete&&i.naturalWidth>0;},id);
 const local=await uploading.locator('img').getAttribute('src');check(local.startsWith('blob:'),'image paste displays local pixels while upload is held');
 check(await uploading.locator('[role=progressbar]').count()===1,'upload progress is separate from the visible image');
 check(await surface(alice).locator(':scope > p').allTextContents().then(t=>t.includes('Prefix ')&&t.includes('suffix')),'pasting an image splits prose at the captured caret');
 await charlie.locator('[data-image-attachment="'+id+'"]').waitFor();check(await charlie.locator('[data-image-attachment="'+id+'"] img').count()===0,'a collaborator receives the attachment identity without the private blob URL');
 await alice.screenshot({path:join(directory,'local-preview-uploading.png'),fullPage:true});
 let releaseRemote;const remote=new Promise(resolve=>releaseRemote=resolve);await alice.route('**/attachments/'+id+'/image',async route=>{if(route.request().method()==='GET')await remote;await route.continue();});
 releaseUpload();await alice.locator('[data-image-attachment="'+id+'"][data-image-status=loading]').waitFor();check(await alice.locator('[data-image-attachment="'+id+'"] img').getAttribute('src')===local,'server preparation does not remove the local preview while remote bytes are pending');
 releaseRemote();await ready(alice,id);await ready(charlie,id);await saved(alice);
 await alice.unroute('**/attachments');
 check(!(await alice.locator('[data-image-attachment="'+id+'"] img').getAttribute('src')).startsWith('blob:'),'successful remote decode replaces the local URL');
 check(await alice.evaluate(url=>window.__releasedImageUrls.includes(url),local),'replaced local object URL is released');
 const doc=await(await alice.context().request.get(baseURL+'/api/documents/welcome')).json();check(!JSON.stringify(doc).includes('blob:'),'blob URLs never enter the saved document response');
 await alice.unroute('**/attachments/*/content');await alice.unroute('**/attachments/'+id+'/image');
 await surface(alice).focus();await alice.keyboard.press('ControlOrMeta+z');await alice.locator('[data-block-id="'+block+'"]').waitFor({state:'detached'});check((await state()).text==='Prefix suffix','one undo restores the exact prose after image paste');await alice.keyboard.press('ControlOrMeta+Shift+z');await ready(alice,id);
 await replace('Select this tail');await select(0,11);await pasteFiles(['first.png','second.png']);await alice.waitForFunction(()=>document.querySelectorAll('[data-image-attachment]').length===2);
 for(const attachment of await alice.locator('[data-image-attachment]').evaluateAll(nodes=>nodes.map(n=>n.dataset.imageAttachment)))await ready(alice,attachment);
 const names=await alice.locator('[data-image-attachment] img').evaluateAll(nodes=>nodes.map(n=>n.alt));check(JSON.stringify(names)===JSON.stringify(['first.png','second.png']),'multiple pasted images preserve clipboard order');
 check((await state()).text.endsWith(' tail'),'image paste replaces only the selected text');
 await alice.context().grantPermissions(['clipboard-read','clipboard-write']);
 await replace('Native clipboard');await select(7);
 await alice.evaluate(async bytes=>{await navigator.clipboard.write([new ClipboardItem({'image/png':new Blob([Uint8Array.from(bytes)],{type:'image/png'})})]);},[...sample]);
 await alice.keyboard.press('ControlOrMeta+v');await alice.locator('[data-image-attachment]').waitFor();const nativeId=await alice.locator('[data-image-attachment]').getAttribute('data-image-attachment');await ready(alice,nativeId);check((await state()).leaves.filter(l=>!l.is_atom).map(l=>l.text).join('')==='Native clipboard','real keyboard paste imports image bytes from the browser clipboard');
 const imageLeaf=(await state()).leaves.find(leaf=>leaf.is_atom);
 await select(imageLeaf.start,imageLeaf.start+1);
 await alice.keyboard.press('ControlOrMeta+c');
 const imageHtml=await copiedImageHtml();
 await writeFile(join(directory,'copy-image.html'),imageHtml);
 const imageSrc=await alice.evaluate(html=>new DOMParser().parseFromString(html,'text/html').querySelector('img')?.getAttribute('src'),imageHtml);
 check(imageSrc?.startsWith('data:image/png;base64,')&&!imageHtml.includes('/attachments/'),'copying one image puts its pixels on the clipboard without an attachment URL: '+imageHtml.slice(0,250));
 await select((await state()).leaves.at(-1).start);
 await alice.keyboard.press('ControlOrMeta+v');
 await alice.waitForFunction(id=>document.querySelectorAll('[data-image-attachment="'+id+'"]').length===2,nativeId);
 check(true,'keyboard copy and paste within one document retains the source attachment');
 await alice.keyboard.press('ControlOrMeta+z');
 await alice.waitForFunction(id=>document.querySelectorAll('[data-image-attachment="'+id+'"]').length===1,nativeId);
 const tail=(await state()).leaves.at(-1);
 await select(tail.start+tail.text.length);
 await surface(alice).evaluate(el=>{
  const data=new DataTransfer();
  data.setData('text/html','<table><tbody><tr><td><p>OD clipboard cell A</p></td><td><p>OD clipboard cell B</p></td></tr></tbody></table><p>OD clipboard after table</p>');
  el.dispatchEvent(new ClipboardEvent('paste',{bubbles:true,cancelable:true,clipboardData:data}));
 });
 await surface(alice).locator('[data-table-content]').waitFor();
 await alice.keyboard.press('ControlOrMeta+a');
 await alice.evaluate(()=>navigator.clipboard.writeText(''));
 await alice.keyboard.press('ControlOrMeta+c');
 const mixedHtml=await copiedImageHtml();
 const shape=await alice.evaluate(html=>{
  const root=new DOMParser().parseFromString(html,'text/html').body;
  return {order:[...root.querySelectorAll('p > img, table, p')].filter(e=>!e.closest('table')||e.tagName==='TABLE').map(e=>e.tagName==='TABLE'?'table':e.tagName==='IMG'?'image':e.textContent).filter(Boolean),cells:[...root.querySelectorAll('td')].map(e=>e.textContent)};
 },mixedHtml);
 check(shape.order.join('|')==='Native |image|clipboard|table|OD clipboard after table'&&shape.cells.join('|')==='OD clipboard cell A|OD clipboard cell B','mixed keyboard copy preserves prose, image and table structure in document order');
 await writeFile(join(directory,'copy-mixed.html'),mixedHtml);
 await alice.evaluate(()=>navigator.clipboard.writeText(''));
 await alice.locator('[data-clipboard-action=copy]').click();
 check((await copiedImageHtml()).includes('OD clipboard cell B'),'selection toolbar copies the same mixed content');
 await replace('Source');
 await select(0,6);
 const corruptRemote='https://127.0.0.1/private.png';
 const rich='<div data-lark-html-role="root"><p>Before image</p><table><tr><td><p>Image in cell</p><img src="'+corruptRemote+'" data-lark-image-uri="fixture" alt="Cell picture"><p>After image in cell</p></td></tr></table><p>After table</p></div>';
 let releasePreparation;const preparationHeld=new Promise(resolve=>releasePreparation=resolve);
 await alice.route('**/attachments/*/image',async route=>{if(route.request().method()==='POST')await preparationHeld;await route.continue();});
 await pasteFiles(['copied-cell.png'],{'text/html':rich});
 const cellImage=surface(alice).locator('[data-table-cell] [data-image-attachment]');
 await cellImage.waitFor();
 const copiedCellId=await cellImage.getAttribute('data-image-attachment'), copiedBlockId=await cellImage.getAttribute('data-block-id');
 await surface(alice).getByText('After table',{exact:true}).waitFor();
 check(await cellImage.getAttribute('data-image-status')!=='ready'&&
   await alice.locator('.image-upload-notice').count()===0,'mixed rich paste inserts its complete structure before the image is prepared');
 await surface(alice).getByText('After table',{exact:true}).click();
 await alice.keyboard.press('End');
 await alice.keyboard.insertText(' while loading');
 await surface(alice).getByText('After table while loading',{exact:true}).waitFor();
 releasePreparation();
 await ready(alice,copiedCellId);
 await alice.unroute('**/attachments/*/image');
 check(await cellImage.getAttribute('data-block-id')===copiedBlockId &&
   await cellImage.locator('[data-image-view]').count()===1,'preparation makes the original image block viewable');
 check(await cellImage.locator('img').getAttribute('alt')==='Cell picture' &&
   (await state()).text.includes('Before image')&&(await state()).text.includes('After image in cell'),'image files preserve the surrounding Feishu prose and table cell position');
 await alice.keyboard.press('ControlOrMeta+z');
 await surface(alice).getByText('After table',{exact:true}).waitFor();
 await alice.keyboard.press('ControlOrMeta+z');
 await cellImage.waitFor({state:'detached'});
 check((await state()).text==='Source','rich paste undoes as one edit');
 await select(0,6);
 let releaseImport;const importHeld=new Promise(resolve=>releaseImport=resolve);
 await alice.route('**/attachments/remote-image',async route=>{await importHeld;await route.continue();});
 await pasteFiles([],{'text/html':rich});
 await surface(alice).getByText('After table',{exact:true}).waitFor();
 await cellImage.locator('.blocks-image-placeholder').waitFor();
 const remoteBlock=await cellImage.getAttribute('data-block-id');
 check(await cellImage.locator('img').count()===0,'remote image paste uses a placeholder in the original document position');
 releaseImport();
 await cellImage.locator('.blocks-image-error').waitFor();
 await alice.unroute('**/attachments/remote-image');
 check(await cellImage.getAttribute('data-block-id')===remoteBlock,'an unavailable remote image keeps its original block and retry action');
 if(process.env.OURDOCS_TEST_REMOTE_IMAGE_URL){
  await replace('Remote source');await select(0,13);
  await pasteFiles([],{'text/html':rich.replace(corruptRemote,process.env.OURDOCS_TEST_REMOTE_IMAGE_URL)});
  await cellImage.waitFor();
  const importedId=await cellImage.getAttribute('data-image-attachment');
  await ready(alice,importedId);
  check(await cellImage.locator('img').getAttribute('src').then(url=>url.startsWith('/api/documents/')),'successful remote paste renders from a private document attachment');
 }
 await replace('Start|End');await select(5,6);
 const inlineImage='data:image/png;base64,'+sample.toString('base64');
 const remoteSource=process.env.OURDOCS_TEST_REMOTE_IMAGE_URL||inlineImage;
 const mixedMedia=[
  '<div data-lark-html-role="root"><h2><strong>Media heading</strong></h2>',
  '<blockquote><ul><li data-list="bullet"><div>Media owner</div><ul>',
  '<div class="ace-line">Owned introduction</div>',
  '<table class="ace-table"><tr><td colspan="2">',
  '<ul><li data-list="done"><div>Media reviewed</div></li></ul>',
  '<blockquote><p>Before inline</p><img alt="Inline diagram" src="'+inlineImage+'"></blockquote>',
  '<p><em>Between images</em></p><img alt="Unavailable diagram" data-lark-image-uri="missing" src="'+corruptRemote+'">',
  '<pre><code data-lark-language="JavaScript">const afterFailure = true;</code></pre>',
  '<img alt="Second diagram" src="'+remoteSource+'"><p>After second</p></td></tr>',
  '<tr><td>Left cell</td><td>Right cell</td></tr></table>',
  '<li data-list="bullet"><div>Nested media item</div></li>',
  '</ul></li></ul></blockquote><p>Media ending</p></div>',
 ].join('');
 await pasteFiles([],{'text/html':mixedMedia,'text/plain':'Incorrect plain fallback'});
 const mediaCell=surface(alice).locator('blockquote li > [data-list-content] td[colspan="2"]');
 await mediaCell.locator('img[alt="Second diagram"]').waitFor();
 const blockOrder=await mediaCell.evaluate(cell=>[...cell.querySelectorAll('[data-block-id]')].map(block=>
  block.matches('[data-image-status=failed]') ? '(failed image)' : block.querySelector('img')?.alt ?? block.textContent.trim()));
 check(blockOrder.join('|')==='Media reviewed|Before inline|Inline diagram|Between images|(failed image)|const afterFailure = true;|Second diagram|After second' &&
  await mediaCell.locator('[data-todo-checkbox]').isChecked() &&
  await mediaCell.locator('blockquote img[alt="Inline diagram"]').count()===1 &&
  await mediaCell.locator('em').textContent()==='Between images',
  'one mixed paste keeps successful and unavailable images in order among tasks, quotes, code and formatted prose');
 const mediaPeer=surface(charlie).locator('blockquote li > [data-list-content] td[colspan="2"]');
 await mediaPeer.locator('img[alt="Second diagram"]').waitFor();
 check(await mediaPeer.locator('img[alt="Inline diagram"]').count()===1 &&
  (await state()).text.startsWith('Start\nMedia heading\n') &&
  (await state()).text.endsWith('Media ending\nEnd'),
  'combined paste replicates with correct ownership and keeps the original focus range boundaries');
 await alice.keyboard.press('ControlOrMeta+z');
 await mediaCell.waitFor({state:'detached'});
 check((await state()).text==='Start|End','one undo removes the entire combined media paste');
 await replace('Word source');await select(0,11);
 const wordMedia = [
  '<div xmlns:w="urn:schemas-microsoft-com:office:word">',
  '<p class="MsoListParagraphCxSpFirst" style="mso-list:l0 level1 lfo1">',
  '<span style="mso-list:Ignore">1.&nbsp;</span>Word item',
  '<v:shape id="dual" alt="Duplicate representation"><v:imagedata src="file:///word/inline.png"></v:imagedata></v:shape>',
  '<img src="'+inlineImage+'" v:shapes="dual" alt="Inline Word picture">After inline</p>',
  '<table><tr><td><p class="MsoNormal"><v:shape id="local">',
  '<v:imagedata src="file:///word/file.png" o:title="Word table picture"></v:imagedata>',
  '</v:shape></p><p>After table picture</p></td></tr></table></div>',
 ].join('');
 await pasteFiles(['word-picture.png'],{'text/html':wordMedia});
 const wordImage = surface(alice).locator('td [data-image-attachment]');
 await wordImage.waitFor();
 await ready(alice,await wordImage.getAttribute('data-image-attachment'));
 check(await surface(alice).locator('[data-image-attachment]').count()===2 &&
  await surface(alice).locator('li > [data-list-content] img[alt="Inline Word picture"]').count()===1 &&
  await surface(alice).locator('li > [data-list-content]').getByText('After inline').count()===1 &&
  await wordImage.locator('img').getAttribute('alt')==='Word table picture' &&
  (await state()).text.includes('After table picture'),
  'Word image placeholders match clipboard files alongside embedded images and keep their table and list positions');
 await alice.keyboard.press('ControlOrMeta+z');
 await wordImage.waitFor({state:'detached'});
 check((await state()).text==='Word source','mixed Word paste is one undoable edit');
 await replace('Grid source');
 await select(0,11);
 await pasteFiles([],{'text/html':rich});
 await surface(alice).locator('[data-table-cell]').getByText('After image in cell',{exact:true}).waitFor();
 const gridTable=surface(alice).locator('[data-table-id]');
 await selectWholeTable(gridTable);
 const gridHtml='<div data-lark-html-role="root"><table><tr><td><p>Grid destination</p><img alt="Grid picture" src="data:image/png;base64,'+sample.toString('base64')+'"></td></tr></table></div>';
 await pasteFiles([],{'text/html':gridHtml});
 await gridTable.getByText('Grid destination',{exact:true}).waitFor();
 const gridImage=gridTable.locator('img[alt="Grid picture"]');
 await gridImage.waitFor();
 check(await gridImage.evaluate(img=>img.closest('[data-table-cell]')!==null),'pasting into a selected grid imports inline image bytes into the matching cell');
 await alice.keyboard.press('Escape');
 await replace('Quote content');await select(5);await chooseBlockType(alice,'quote');await select(3);await pasteFiles(['quoted.png']);await alice.locator('blockquote [data-image-attachment]').waitFor();check(true,'pasted images remain inside their quote container');
 await replace('');await alice.keyboard.insertText('/table');await alice.locator('[data-command-id=table]').click();await surface(alice).locator('[data-table-cell]').first().locator('p').click();await pasteFiles(['cell.png']);await alice.locator('[data-table-cell] [data-image-attachment]').waitFor();check(true,'cell image paste uses the same upload pipeline');
 const cellId=await alice.locator('[data-table-cell] [data-image-attachment]').getAttribute('data-image-attachment');await ready(alice,cellId);
 const table=surface(alice).locator('[data-table-id]');
 const tableTools=await selectWholeTable(table);
 await tableTools.getByRole('button',{name:'Delete table',exact:true}).click();
 await table.waitFor({state:'detached'});
 await replace('Toolbar paste');await select(0,7);
 await alice.evaluate(bytes=>{Object.defineProperty(navigator.clipboard,'read',{configurable:true,value:async()=>[{types:['image/png'],getType:async()=>new Blob([Uint8Array.from(bytes)],{type:'image/png'})}]});},[...sample]);
 await alice.locator('[data-clipboard-action=paste]').click();await alice.locator('[data-image-attachment]').waitFor();const toolbarId=await alice.locator('[data-image-attachment]').getAttribute('data-image-attachment');await ready(alice,toolbarId);check((await state()).text.trimEnd().endsWith(' paste'),'toolbar Paste accepts clipboard images and preserves the suffix');
 await replace('Retry image');await select(0);let fail=true;await alice.route('**/attachments/*/content',async route=>{if(route.request().method()==='PUT'&&fail){fail=false;await route.abort();}else await route.continue();});await pasteFiles(['retry.png']);
 const failed=alice.locator('[data-image-status=failed]');await failed.waitFor();const failedId=await failed.getAttribute('data-image-attachment');check((await failed.locator('img').getAttribute('src')).startsWith('blob:'),'failed upload keeps its local preview');
 await failed.evaluate(el=>el.style.width='132px');
 const retry=failed.getByRole('button',{name:'Try again',exact:true});await retry.scrollIntoViewIfNeeded();
 check(await retry.evaluate(button=>{const image=button.closest('[data-image-attachment]').getBoundingClientRect(),r=button.getBoundingClientRect();return r.width>=72&&r.height>=32&&r.left>=image.left&&r.right<=image.right&&r.top>=image.top&&r.bottom<=image.bottom&&document.elementFromPoint(r.x+r.width/2,r.y+r.height/2)?.closest('button')===button;}),'narrow cell image errors retain a fully visible and hit-testable retry button');
 const retryUpload=alice.waitForRequest(req=>req.method()==='PUT'&&req.url().includes('/attachments/'+failedId+'/content'));
 await failed.getByRole('button',{name:'Try again',exact:true}).click();await retryUpload;await ready(alice,failedId);check(await alice.locator('[data-image-attachment]').count()===1,'retry retains one image block and the attachment identity');await alice.unroute('**/attachments/*/content');
 await replace('Delete during reservation');
 let releasePendingReservation;
 const pendingReservation = new Promise(resolve => { releasePendingReservation = resolve; });
 await alice.route('**/attachments', async route => {
  if (route.request().method() === 'POST') await pendingReservation;
  await route.continue().catch(() => {});
 });
 const reserving = alice.waitForRequest(req => req.method() === 'POST' && req.url().endsWith('/attachments'));
 await pasteFiles(['deferred-reservation.png']);
 await reserving;
 const reservingBlock = surface(alice).locator('[data-image-attachment]');
 const reservingId = await reservingBlock.getAttribute('data-image-attachment');
 const cancelledReservation = alice.waitForResponse(response => response.request().method() === 'DELETE' && response.url().endsWith('/attachments/'+reservingId));
 await surface(alice).focus();
 await alice.keyboard.press('ControlOrMeta+a');
 await alice.keyboard.press('Backspace');
 await reservingBlock.waitFor({state:'detached'});
 releasePendingReservation();
 check((await (await cancelledReservation).json()).status === 'cancelled', 'deleting before reservation completes still releases the server reservation');
 await alice.unroute('**/attachments');
 await replace('Repeated image paste');
 const reservedNames = [];
 await alice.route('**/attachments', async route => {
  if (route.request().method() === 'POST') reservedNames.push(route.request().postDataJSON().filename);
  await route.continue();
 });
 let lastDeletedIds = [];
 for (let round = 0; round < 3; round++) {
  let releaseHeldUpload;
  const holdUpload = new Promise(resolve => { releaseHeldUpload = resolve; });
  await alice.route('**/attachments/*/content', async route => {
   if (route.request().method() === 'PUT') await holdUpload;
   await route.continue().catch(() => {});
  });
  const uploadingRequest = alice.waitForRequest(req => req.method() === 'PUT' && req.url().endsWith('/content'));
  await pasteFiles([`active-${round}.png`, `queued-${round}.png`]);
  const uploadRequest = await uploadingRequest;
  const blocks = surface(alice).locator('[data-image-attachment]');
  await alice.waitForFunction(() => document.querySelectorAll('.blocks-surface [data-image-attachment]').length === 2);
  lastDeletedIds = await blocks.evaluateAll(nodes => nodes.map(node => node.dataset.imageAttachment));
  const activePreview = await blocks.first().locator('img').getAttribute('src');
  const stopped = alice.waitForEvent('requestfailed', { predicate: req => req === uploadRequest, timeout: 10000 });
  const cancelled = alice.waitForResponse(response => response.request().method() === 'DELETE' && response.url().endsWith('/attachments/'+lastDeletedIds[0]));
  await surface(alice).focus();
  await alice.keyboard.press('ControlOrMeta+a');
  await alice.keyboard.press('Backspace');
  await blocks.first().waitFor({state:'detached'});
  await stopped;
  check((await (await cancelled).json()).status === 'cancelled', 'deleting a pending block releases its server reservation');
  releaseHeldUpload();
  await alice.unroute('**/attachments/*/content');
  check(await alice.evaluate(url => window.__releasedImageUrls.includes(url), activePreview), 'deleting a pending block releases its local preview');
 }
 check(JSON.stringify(reservedNames) === JSON.stringify(['active-0.png', 'active-1.png', 'active-2.png']), 'repeated paste skips queued uploads when their blocks were deleted');
 await alice.keyboard.press('ControlOrMeta+z');
 for (const restored of lastDeletedIds) await ready(alice, restored);
 check(await surface(alice).locator('[data-image-attachment]').count() === 2, 'undo restores the two original blocks and resumes their transfers');
 await alice.unroute('**/attachments');
 await replace('Internal');await select(0,8);
 const copied=await surface(alice).evaluate(el=>JSON.parse(document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).clipboard(JSON.stringify({kind:'copy',internal:'',html:'',text:'',plain:false}))));
 await select(8);await pasteFiles(['ignored.png'],{'application/x-ourdocs-fragment+json':copied.internal});await alice.waitForFunction(()=>document.querySelector('.blocks-surface').textContent.includes('InternalInternal'));check(await alice.locator('[data-image-attachment]').count()===0&&(await state()).leaves.map(l=>l.text).join('')==='InternalInternal','internal rich fragments take precedence over clipboard file representations');
 await replace('Code');await chooseBlockType(alice,'code-block');await select(4);await pasteFiles(['code-image.png'],{'text/plain':' text fallback'});await alice.waitForFunction(()=>document.querySelector('.blocks-code-block')?.textContent==='Code text fallback');check(await alice.locator('[data-image-attachment]').count()===0,'code context keeps the text alternative instead of uploading an image');
 await saved(alice);await alice.reload();await surface(alice).waitFor();check((await state()).leaves.map(l=>l.text).join('')==='Code text fallback','paste changes persist and restore without local-only URLs');
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Image paste and local preview passed ('+assertions+' assertions). Evidence: '+directory);
}catch(error){console.error(error.stack||String(error));console.error(log);console.error(network);for(const context of contexts)for(const page of context.pages()){console.error(await page.locator('body').innerText());console.error(await page.locator('[data-image-attachment]').evaluateAll(elements=>elements.map(el=>({id:el.dataset.imageAttachment,status:el.dataset.imageStatus,html:el.innerHTML}))));console.error('errors',errors);await page.screenshot({path:join(directory,'failure-'+contexts.indexOf(context)+'.png'),fullPage:true});}throw error;}finally{await writeFile(join(directory,'server.log'),log);for(const context of contexts)await context.close();await closeBrowser(browser);if(server)await stopChildServer(server);}
