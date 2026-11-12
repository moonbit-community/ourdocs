import assert from 'node:assert/strict';
import {spawn, spawnSync} from 'node:child_process';
import {once} from 'node:events';
import {mkdir, mkdtemp, copyFile, writeFile} from 'node:fs/promises';
import {join, resolve} from 'node:path';
import {chromium, request} from 'playwright';
import {syntaxAssets} from './syntax-assets.mjs';
import {shellAssets} from './shell-assets.mjs';
import {chooseBlockType} from './editor-test-actions.mjs';
import {testPng} from './image-test-fixtures.mjs';
import {stopChildServer, closeBrowser} from './browser-test-cleanup.mjs';

const root=resolve(import.meta.dirname,'..');
await mkdir(join(root,'.preview'),{recursive:true});
const directory=await mkdtemp(join(root,'.preview/image-blocks-'));
const assets=join(directory,'public');await mkdir(assets);
await syntaxAssets(assets);
for(const file of ['index.html','styles.css','favicon.svg','offline-worker.js'])await copyFile(join(root,'frontend/public',file),join(assets,file));
await copyFile(join(root,'editor/theme.css'),join(assets,'editor.css'));
await copyFile(join(root,'_build/js/release/build/ourdocs/frontend/main/main.js'),join(assets,'app.js'));
await shellAssets(assets);
const port=process.env.OURDOCS_IMAGE_PORT||'4523',baseURL='http://127.0.0.1:'+port;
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
async function saved(page){await page.locator('[data-connection-status="connected"]').waitFor();await page.locator('[data-save-status="saved"]').waitFor();}
async function open(username){const context=await browser.newContext({viewport:{width:1440,height:1000},reducedMotion:'reduce'});contexts.push(context);if(process.env.OURDOCS_FORCE_FALLBACK==='1')await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));const page=await context.newPage();page.on('pageerror',error=>errors.push(error.message));page.on('response',async response=>{if(response.url().includes('/attachment'))network.push({path:new URL(response.url()).pathname,status:response.status(),body:response.request().resourceType()==='image'?'<image bytes>':await response.text().catch(()=>'<unavailable>')});});page.on('requestfailed',req=>network.push({path:new URL(req.url()).pathname,error:req.failure()}));await page.goto(baseURL+'/documents/welcome');await page.getByLabel('Username',{exact:true}).fill(username);await page.getByLabel('Password',{exact:true}).fill('Ourdocs123!');await page.getByRole('button',{name:'Sign in',exact:true}).click();await surface(page).waitFor();await saved(page);return page;}
async function insertImage(page){const chooser=page.waitForEvent('filechooser');await chooseBlockType(page,'image');await(await chooser).setFiles(file);await page.locator('[data-image-attachment]').last().waitFor();}
async function ready(page,id){await page.locator(`[data-image-attachment="${id}"]`).scrollIntoViewIfNeeded();await page.locator(`[data-image-attachment="${id}"][data-image-status="ready"]`).waitFor();await page.waitForFunction(id=>{const img=document.querySelector(`[data-image-attachment="${id}"] img`);return img?.complete&&img.naturalWidth>0;},id);}
async function imageAction(page,id,action){const block=page.locator(`[data-image-attachment="${id}"]`);await block.hover();await page.getByRole('button',{name:'Block actions',exact:true}).click();await page.locator(`[data-command-id="${action}"]`).click();await page.locator('[data-command-menu]').waitFor({state:'hidden'});}
try{
 await start();
 const alice=await open('alice'),charlie=await open('charlie');
 await surface(alice).click();await alice.keyboard.press('ControlOrMeta+Home');
 // Insert from the plus menu without replacing the hovered paragraph.
 await surface(alice).locator('[data-block-id]').first().hover();
 await alice.getByRole('button',{name:'Insert block below',exact:true}).click();
 const firstChooser=alice.waitForEvent('filechooser');
 await alice.locator('[data-command-id="image"]').click();
 await(await firstChooser).setFiles(file);
 await alice.locator('[data-image-attachment]').first().waitFor();
 const image=alice.locator('[data-image-attachment]').first();
 const id=await image.getAttribute('data-image-attachment');
 await ready(alice,id);await ready(charlie,id);await saved(alice);await saved(charlie);
 check(await image.getAttribute('data-block-atomic')==='image','image is an atomic block');
 // A second instance may fail after a signature expires; the first instance's
 // decoded pixels and source must remain unchanged throughout renewal/failure.
 const originalBlock=await image.getAttribute('data-block-id');
 const originalImage=alice.locator(`[data-block-id="${originalBlock}"] img`);
 const originalSource=await originalImage.getAttribute('src');
 let duplicateFailures=0;
 await alice.route('**/attachment-access',async route=>{
   const response=await route.fetch();const body=await response.json();
   const access=body.attachments?.[id]?.access;if(access)access.url+='?renewed=duplicate';
   await route.fulfill({response,json:body});
 });
 await alice.route(`**/attachments/${id}/image*`,async route=>{
   if(route.request().method()==='GET'){duplicateFailures++;await route.abort();}else await route.continue();
 });
 await imageAction(alice,id,'duplicate');
 await alice.waitForFunction(({id,originalBlock})=>[...document.querySelectorAll('[data-image-attachment]')].some(el=>el.dataset.imageAttachment===id&&el.dataset.blockId!==originalBlock),{id,originalBlock});
 const duplicateBlock=await alice.locator(`[data-image-attachment="${id}"]`).evaluateAll((elements,originalBlock)=>elements.find(el=>el.dataset.blockId!==originalBlock).dataset.blockId,originalBlock);
 const second=alice.locator(`[data-block-id="${duplicateBlock}"]`);await second.scrollIntoViewIfNeeded();
 await second.locator('.blocks-image-error').waitFor();
 check(duplicateFailures===2,'a repeated-instance load failure receives only one renewal');
 check(await originalImage.getAttribute('src')===originalSource,'renewing a failed duplicate preserves the decoded instance source');
 check(await alice.locator(`[data-block-id="${originalBlock}"]`).getAttribute('data-image-status')==='ready'&&await originalImage.evaluate(img=>img.complete&&img.naturalWidth>0),'a failed duplicate cannot cover an already loaded instance with an error');
 await alice.unroute(`**/attachments/${id}/image*`);await alice.unroute('**/attachment-access');
 await second.getByRole('button',{name:'Try again',exact:true}).click();
 await second.locator('img').waitFor();await alice.waitForFunction(block=>document.querySelector(`[data-block-id="${block}"]`)?.dataset.imageStatus==='ready',duplicateBlock);
 await second.click();await alice.keyboard.press('Backspace');await second.waitFor({state:'hidden'});
 check(await originalImage.getAttribute('src')===originalSource,'retry and deletion of a duplicate preserve the original source');

 const source=await image.locator('img').getAttribute('src');check(source.includes('/attachments/'+id+'/image'),'image uses authorized representation');
 check(await image.locator('img').getAttribute('alt')==='diagram.png','image has accessible alt text');
 const blockId=await image.getAttribute('data-block-id');
 await imageAction(alice,id,'move-down');await charlie.waitForFunction(({blockId})=>[...document.querySelectorAll('[data-block-id]')].findIndex(el=>el.dataset.blockId===blockId)>0,{blockId});
 check(await image.getAttribute('data-image-attachment')===id,'movement preserves attachment identity');
 await image.hover();const dragHandle=alice.locator(`[data-block-rail="${blockId}"] [data-drag-handle]`);
 const from=await dragHandle.boundingBox(),target=await surface(alice).locator('[data-block-id]').first().boundingBox();
 await alice.mouse.move(from.x+from.width/2,from.y+from.height/2);await alice.mouse.down();
 await alice.mouse.move(target.x+80,target.y+2,{steps:12});await alice.locator('.editor-drop-indicator').waitFor();
 check(await alice.locator('.editor-drag-preview img').count()===1,'drag previews the image');
 await alice.mouse.up();await alice.waitForFunction(blockId=>document.querySelector('[data-block-id]')?.dataset.blockId===blockId,blockId);
 check(await image.getAttribute('data-block-id')===blockId,'pointer drag preserves the image block identity');

 await image.click();await alice.keyboard.press('Enter');
 await alice.keyboard.insertText('After the image');
 await alice.waitForFunction(()=>document.querySelector('.blocks-surface').textContent.includes('After the image'));
 check(await image.count()===1,'Enter preserves the image and creates prose');
 await imageAction(alice,id,'delete');await alice.locator(`[data-image-attachment="${id}"]`).waitFor({state:'hidden'});
 await alice.keyboard.press('ControlOrMeta+z');await ready(alice,id);await ready(charlie,id);
 check(await image.count()===1,'undo restores image identity and content');
 await saved(alice);await alice.reload();await ready(alice,id);
 check(await alice.locator(`[data-image-attachment="${id}"]`).getAttribute('data-block-id')===blockId,'reload restores the same block ID');
 // A failed fetch gets one forced renewal, and repeated failure stops.
 let imageAttempts=0;
 await alice.route(`**/attachments/${id}/image`,async route=>{
   if(route.request().method()==='GET'&&++imageAttempts===1)await route.abort();else await route.continue();
 });
 await alice.reload();await ready(alice,id);
 check(imageAttempts===2,'one failed image fetch renews and retries exactly once');
 await alice.unroute(`**/attachments/${id}/image`);
 imageAttempts=0;
 await alice.route(`**/attachments/${id}/image`,async route=>{if(route.request().method()==='GET'){imageAttempts++;await route.abort();}else await route.continue();});
 await alice.reload();await alice.locator(`[data-image-attachment="${id}"][data-image-status="failed"]`).waitFor();
 check(imageAttempts===2,'repeated image errors stop after the forced renewal');
 await alice.unroute(`**/attachments/${id}/image`);
 await alice.locator(`[data-image-attachment="${id}"]`).getByRole('button',{name:'Try again',exact:true}).click();await ready(alice,id);
 // Access requests interrupted by a network failure resume on reconnect.
 await alice.route('**/attachment-access',route=>route.abort());await alice.reload();
 await alice.locator(`[data-image-attachment="${id}"][data-image-status="failed"]`).waitFor();
 await alice.unroute('**/attachment-access');await alice.evaluate(()=>window.dispatchEvent(new Event('online')));await ready(alice,id);
 check(await alice.locator(`[data-image-attachment="${id}"] img`).getAttribute('src')===source,'reconnect restores attachment access');
 await saved(alice);
 await alice.screenshot({path:join(directory,'image-desktop.png'),fullPage:true});
 await alice.setViewportSize({width:390,height:844});await alice.locator(`[data-image-attachment="${id}"]`).scrollIntoViewIfNeeded();
 check(await alice.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'image fits mobile width');
 await alice.screenshot({path:join(directory,'image-mobile.png')});await alice.setViewportSize({width:1440,height:1000});
 // Fail one upload before it reaches the backend, then retry the same identity.
 await surface(alice).click();await alice.keyboard.press('ControlOrMeta+End');
 let fail=true;await alice.route('**/attachments/*/content',async route=>{if(route.request().method()==='PUT'&&fail){fail=false;await route.abort();}else await route.continue();});
 await alice.keyboard.press('Enter');await alice.keyboard.insertText('/image');
 const retryChooser=alice.waitForEvent('filechooser');
 await alice.locator('[data-command-id="image"]').click();
 await(await retryChooser).setFiles(file);
 const failed=alice.locator('[data-image-attachment][data-image-status="failed"]');await failed.waitFor();const failedId=await failed.getAttribute('data-image-attachment');
 await failed.getByRole('button',{name:'Try again',exact:true}).click();await ready(alice,failedId);
 check(await alice.locator(`[data-image-attachment="${failedId}"]`).count()===1,'retry reuses the same image identity');
 await alice.unroute('**/attachments/*/content');
 // Delete an in-flight image and allow its upload to finish afterward.
 let release;const held=new Promise(resolve=>{release=resolve;});let intercepted=false;
 await alice.route('**/attachments/*/content',async route=>{if(route.request().method()==='PUT'&&!intercepted){intercepted=true;await held;}await route.continue();});
 await surface(alice).click();await alice.keyboard.press('ControlOrMeta+End');await insertImage(alice);
 const uploading=alice.locator('[data-image-status="uploading"]').last();await uploading.waitFor();const deletedId=await uploading.getAttribute('data-image-attachment');
 await imageAction(alice,deletedId,'delete');release();
 await alice.waitForResponse(response=>response.url().includes('/attachments/'+deletedId+'/image')&&response.request().method()==='POST');
 check(await alice.locator(`[data-image-attachment="${deletedId}"]`).count()===0,'upload completion cannot resurrect a deleted block');
 await alice.keyboard.press('ControlOrMeta+z');await ready(alice,deletedId);
 check(await alice.locator(`[data-image-attachment="${deletedId}"]`).count()===1,'undo after upload completion restores the finished image');
 await alice.unroute('**/attachments/*/content');await saved(alice);
 const api=await request.newContext({baseURL,extraHTTPHeaders:{'X-Ourdocs-Request':'1'}});
 await api.post('/api/login',{data:{username:'alice',password:'Ourdocs123!'}});
 const doc=await(await api.get('/api/documents/welcome')).json();
 check(doc.content.schema_version===7,'images require schema 7');
 check((await api.put('/api/documents/welcome/state',{data:{...doc.content,schema_version:6}})).status()===400,'old writers cannot overwrite image documents');
 const outsider=await request.newContext({baseURL,extraHTTPHeaders:{'X-Ourdocs-Request':'1'}});await outsider.post('/api/login',{data:{username:'bob',password:'Ourdocs123!'}});
 check((await outsider.get(`/api/documents/welcome/attachments/${id}/image`)).status()===404,'nonmembers cannot read image bytes');
 await api.dispose();await outsider.dispose();
 await stopChildServer(server);await start();await alice.reload();await ready(alice,id);await ready(alice,failedId);await ready(alice,deletedId);
 check(errors.length===0,'no browser exceptions: '+errors.join('; '));
 console.log(`Image blocks passed (${assertions} assertions${process.env.OURDOCS_FORCE_FALLBACK==='1'?'; compatibility':''}). Evidence: ${directory}`);
}catch(error){console.error(log);console.error(network);for(const context of contexts)for(const page of context.pages()){console.error(await page.locator('body').innerText());console.error(await page.locator('[data-image-attachment]').evaluateAll(elements=>elements.map(el=>({id:el.dataset.imageAttachment,status:el.dataset.imageStatus,html:el.innerHTML}))));console.error('errors',errors);await page.screenshot({path:join(directory,'failure-'+contexts.indexOf(context)+'.png'),fullPage:true});}throw error;}finally{await writeFile(join(directory,'server.log'),log);for(const context of contexts)await context.close();await closeBrowser(browser);if(server)await stopChildServer(server);}
