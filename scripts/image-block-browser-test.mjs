import { writeEditorCss } from './editor-css.mjs';
import assert from 'node:assert/strict';
import {spawn, spawnSync} from 'node:child_process';
import {once} from 'node:events';
import {mkdir, mkdtemp, copyFile, writeFile} from 'node:fs/promises';
import {join, resolve} from 'node:path';
import {chromium, request} from 'playwright';
import {syntaxAssets} from './syntax-assets.mjs';
import {shellAssets} from './shell-assets.mjs';
import {chooseBlockType,openBlockActions} from './editor-test-actions.mjs';
import {testPng,pngPixelSamples,webpFixtures} from './image-test-fixtures.mjs';
import {stopChildServer, closeBrowser} from './browser-test-cleanup.mjs';

const root=resolve(import.meta.dirname,'..');
await mkdir(join(root,'.preview'),{recursive:true});
const directory=await mkdtemp(join(root,'.preview/image-blocks-'));
const assets=join(directory,'public');await mkdir(assets);
await syntaxAssets(assets);
for(const file of ['index.html','styles.css','favicon.svg','offline-worker.js'])await copyFile(join(root,'frontend/public',file),join(assets,file));
await writeEditorCss(root, assets);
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
const documentScroll = page => page.locator('[data-editor-scrollport]').evaluate(pane => ({
  x: pane.scrollLeft, y: pane.scrollTop,
}));
async function saved(page){await page.locator('[data-connection-status="connected"]').waitFor({ state: 'attached' });await page.locator('[data-save-status="saved"]').waitFor({ state: 'attached' });}
async function open(username, options = {}) {
  // Keep attachment requests visible to the test's page.route handlers.
  const context = await browser.newContext({
    serviceWorkers: 'block', viewport: { width: 1440, height: 1000 }, reducedMotion: 'reduce', ...options,
  });
  contexts.push(context);
  if (process.env.OURDOCS_FORCE_FALLBACK === '1') {
    await context.addInitScript(() => Object.defineProperty(window, 'EditContext', { value: undefined, configurable: true }));
  }
  const page = await context.newPage();
  page.on('pageerror', error => errors.push(error.message));
  page.on('response', async response => {
    if (!response.url().includes('/attachment')) return;
    network.push({
      path: new URL(response.url()).pathname,
      status: response.status(),
      body: response.request().resourceType() === 'image' ? '<image bytes>' : await response.text().catch(() => '<unavailable>'),
    });
  });
  page.on('requestfailed', request => network.push({ path: new URL(request.url()).pathname, error: request.failure() }));
  await page.goto(baseURL + '/documents/welcome');
  await page.getByLabel('Username or email', { exact: true }).fill(username);
  await page.getByLabel('Password', { exact: true }).fill('Ourdocs123!');
  await page.getByRole('button', { name: 'Sign in', exact: true }).click();
  await surface(page).waitFor();
  await saved(page);
  return page;
}
async function insertImage(page, asset = file) {
  const [chooser] = await Promise.all([page.waitForEvent('filechooser'), chooseBlockType(page, 'image')]);
  await chooser.setFiles(asset);
}
async function ready(page,id){await page.locator(`[data-image-attachment="${id}"]`).scrollIntoViewIfNeeded();await page.locator(`[data-image-attachment="${id}"][data-image-status="ready"]`).waitFor();await page.waitForFunction(id=>{const img=document.querySelector(`[data-image-attachment="${id}"] img`);return img?.complete&&img.naturalWidth>0;},id);}
async function imageAction(page,id,action){const blockId=await page.locator(`[data-image-attachment="${id}"]`).getAttribute('data-block-id');await openBlockActions(page,blockId);await page.locator(`[data-command-id="${action}"]`).click();await page.locator('[data-command-menu]').waitFor({state:'hidden'});}
async function imageGeometry(page, id) {
  return page.locator(`[data-image-attachment="${id}"]`).evaluate(block => {
    const {width, height} = block.querySelector('.blocks-image-media').getBoundingClientRect();
    return {width, height, blockHeight: block.getBoundingClientRect().height};
  });
}
async function imageGutters(image) {
  return image.evaluate(img => {
    const frame = img.closest('[data-image-attachment]').parentElement;
    const bounds = frame.getBoundingClientRect();
    const style = getComputedStyle(frame);
    const rect = img.getBoundingClientRect();
    return {
      left: rect.left - bounds.left - parseFloat(style.paddingLeft),
      right: bounds.right - parseFloat(style.paddingRight) - rect.right,
    };
  });
}
function correctRatio(box,width,height){return Math.abs(box.height-box.width*height/width)<1;}
try{
 await start();
 const alice=await open('alice'),charlie=await open('charlie');
 await surface(alice).click();await alice.keyboard.press('ControlOrMeta+Home');
 let releaseFirstUpload;
 const firstUpload=new Promise(resolve=>{releaseFirstUpload=resolve;});
 await alice.route('**/attachments/*/content',async route=>{if(route.request().method()==='PUT')await firstUpload;await route.continue();});
 // Insert below from the block menu, then use the insertion command palette.
 await surface(alice).locator('[data-block-id]').first().hover();
 const firstBlockId=await surface(alice).locator('[data-block-id]').first().getAttribute('data-block-id');
 await alice.locator(`[data-block-rail=${JSON.stringify(firstBlockId)}] [data-drag-handle]`).click();
 await alice.locator('[data-command-id=insert]').click();
 await alice.locator('[data-command-menu]').waitFor({state:'hidden'});
 await alice.keyboard.type('/image');
 const firstChooser=alice.waitForEvent('filechooser');
 await alice.locator('[data-command-id="image"]').scrollIntoViewIfNeeded();
 const beforePickerScroll = await documentScroll(alice);
 await alice.locator('[data-command-id="image"]').click();
 const firstPicker=await firstChooser;
 check(await alice.locator('[data-command-menu]').count()===0,'slash menu is already removed when the native picker opens');
 await alice.waitForTimeout(250);
 check(await alice.locator('[data-command-menu]').count()===0,'choosing an image keeps the slash menu closed while the system picker is pending');
 const pickerScroll = await documentScroll(alice);
 check(pickerScroll.x === beforePickerScroll.x && pickerScroll.y === beforePickerScroll.y,
   'opening the image picker preserves the document scroll position');
 await firstPicker.setFiles(file);
 await alice.locator('[data-image-attachment]').first().waitFor();
 const image=alice.locator('[data-image-attachment]').first();
 const id=await image.getAttribute('data-image-attachment');
 await alice.locator('[data-image-status="uploading"]').waitFor();
 await image.locator('img[src^="blob:"]').evaluate(img => img.decode());
 const pending=await imageGeometry(alice,id);
 check(await image.locator('img').evaluate(img=>img.src.startsWith('blob:')&&img.complete&&img.naturalWidth>0),'selected image shows local pixels before upload completes');
 check(await image.locator('[role=progressbar]').count()===1,'upload progress overlays the local preview');
 check(Math.abs(pending.width - 600) < 1 && correctRatio(pending,600,240),'upload placeholder reserves the unscaled image size before any bytes are uploaded');
 await charlie.locator(`[data-image-attachment="${id}"]`).waitFor();
 check(correctRatio(await imageGeometry(charlie,id),600,240),'a collaborator uses the shared image dimensions before preparation');
 await alice.screenshot({path:join(directory,'image-placeholder-desktop.png'),fullPage:true});
 await alice.setViewportSize({width:390,height:844});await image.scrollIntoViewIfNeeded();
 const narrow = await imageGeometry(alice,id);
 check(narrow.width < pending.width && correctRatio(narrow,600,240),'narrow upload placeholder scales down while preserving the image ratio');
 await alice.screenshot({path:join(directory,'image-placeholder-mobile.png')});
 await alice.setViewportSize({width:1440,height:1000});
 releaseFirstUpload();
 await ready(alice,id);await ready(charlie,id);await saved(alice);await saved(charlie);
 await alice.unroute('**/attachments/*/content');
 const loaded=await imageGeometry(alice,id);
 check(Math.abs(loaded.height-pending.height)<1,'completing upload preserves the placeholder height');
 check(await image.getAttribute('data-block-atomic')==='image','image is an atomic block');
 const unselectedPixels=pngPixelSamples(await image.locator('img').screenshot());
 await image.click();await alice.waitForFunction(id=>document.querySelector(`[data-image-attachment="${id}"]`)?.hasAttribute('data-block-selected'),id);
 await alice.getByRole('toolbar').waitFor();
 check(await alice.getByRole('toolbar').getByRole('button').count()===5&&await alice.getByRole('toolbar').locator('[data-clipboard-action]').count()===3,'image selection exposes clipboard and block actions without text formatting');
 await alice.getByRole('toolbar').locator('[data-selection-action=delete]').click();await image.waitFor({state:'detached'});await surface(alice).focus();await alice.keyboard.press('ControlOrMeta+z');await ready(alice,id);check(await image.getAttribute('data-image-attachment')===id,'toolbar deletion undoes to the same image attachment');
 await image.click();await alice.getByRole('toolbar').waitFor();
 const selectedPixels=await image.locator('img').screenshot({path:join(directory,'image-selected-pixels.png')});
 check(JSON.stringify(unselectedPixels)===JSON.stringify(pngPixelSamples(selectedPixels)),'selecting an image preserves its visible pixels');
 await alice.screenshot({path:join(directory,'image-selected-desktop.png'),fullPage:true});
 // Small pointer movement during a click must not collapse atomic selection.
 const clickBox=await image.boundingBox();
 await alice.mouse.move(clickBox.x+clickBox.width*.7,clickBox.y+clickBox.height*.6);
 await alice.mouse.down();await alice.mouse.move(clickBox.x+clickBox.width*.7+2,clickBox.y+clickBox.height*.6+1);await alice.mouse.up();
 check(await image.getAttribute('data-block-selected')!==null,'a slightly moving click keeps the whole image selected');
 await alice.mouse.move(clickBox.x+clickBox.width*.15,clickBox.y+clickBox.height*.3);await alice.mouse.down();
 await alice.mouse.move(clickBox.x+clickBox.width*.8,clickBox.y+clickBox.height*.7,{steps:8});await alice.mouse.up();
 check(await image.getAttribute('data-block-selected')!==null,'dragging within the image keeps the whole atomic selection');
 for(const [x,y]of [[.05,.15],[.5,.5],[.95,.85]]){
   await surface(alice).locator('[data-block-id]').first().click();
   const box=await image.boundingBox();await alice.mouse.click(box.x+box.width*x,box.y+box.height*y);
   check(await image.getAttribute('data-block-selected')!==null,'clicking any image region selects the image');
 }
 await alice.screenshot({path:join(directory,'image-selected-desktop.png'),fullPage:true});
 await alice.setViewportSize({width:390,height:844});await image.scrollIntoViewIfNeeded();
 await surface(alice).locator('[data-block-id]').first().click();
 const narrowUnselectedPixels=pngPixelSamples(await image.locator('img').screenshot());
 await image.click();await alice.waitForFunction(id=>document.querySelector(`[data-image-attachment="${id}"]`)?.hasAttribute('data-block-selected'),id);
 check(JSON.stringify(narrowUnselectedPixels)===JSON.stringify(pngPixelSamples(await image.locator('img').screenshot())),'narrow selected images remain visible');
 await alice.screenshot({path:join(directory,'image-selected-mobile.png')});await alice.setViewportSize({width:1440,height:1000});
 const peerImage=charlie.locator(`[data-image-attachment="${id}"] img`);
 await peerImage.scrollIntoViewIfNeeded();
 await charlie.waitForFunction(()=>[...document.querySelectorAll('[data-peer-anchor]')].some(el=>el.dataset.peerAnchor!==el.dataset.peerFocus));
 check(JSON.stringify(unselectedPixels)===JSON.stringify(pngPixelSamples(await peerImage.screenshot())),'a collaborator selection cannot cover the image pixels');
 await surface(alice).focus();await alice.keyboard.press('ControlOrMeta+a');
 check(JSON.stringify(unselectedPixels)===JSON.stringify(pngPixelSamples(await image.locator('img').screenshot())),'a text selection spanning the image also preserves its pixels');
 await image.click();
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
 const preview=await alice.locator('.editor-drag-preview').evaluate(frame=>{
   const bounds=frame.getBoundingClientRect(), thumbnail=frame.querySelector('img').getBoundingClientRect();
   const style=getComputedStyle(frame);
   const horizontalInset=parseFloat(style.paddingLeft)+parseFloat(style.paddingRight)+parseFloat(style.borderLeftWidth)+parseFloat(style.borderRightWidth);
   return {width:thumbnail.width,height:thumbnail.height,extraWidth:bounds.width-thumbnail.width-horizontalInset};
 });
 check(preview.width<=360&&preview.height<=120&&correctRatio(preview,600,240),'drag thumbnail fits both dimensions and preserves the source aspect ratio');
 check(Math.abs(preview.extraWidth)<1,'drag frame fits the scaled thumbnail and its padding');
 await alice.mouse.up();await alice.waitForFunction(blockId=>document.querySelector('[data-block-id]')?.dataset.blockId===blockId,blockId);
 check(await image.getAttribute('data-block-id')===blockId,'pointer drag preserves the image block identity');

 await image.click();await alice.keyboard.press('Enter');
 const emptyImageFollower=await surface(alice).evaluate(el=>{const state=document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state;return state.leaves.find(leaf=>leaf.start===state.focus).id;});
 await alice.keyboard.press('Backspace');await alice.locator(`[data-block-id="${emptyImageFollower}"]`).waitFor({state:'detached'});
 await alice.waitForFunction(id=>document.querySelector(`[data-image-attachment="${id}"]`)?.hasAttribute('data-block-selected'),id);
 check(await image.count()===1,'Backspace on the empty image follower deletes only that paragraph and selects the image');
 await saved(alice);await charlie.locator(`[data-block-id="${emptyImageFollower}"]`).waitFor({state:'detached'});
 check(await charlie.locator(`[data-image-attachment="${id}"]`).count()===1,'empty follower removal preserves the shared image for collaborators');
 await alice.keyboard.press('Backspace');await image.waitFor({state:'hidden'});
 await alice.keyboard.press('ControlOrMeta+z');await ready(alice,id);check(await alice.locator(`[data-block-id="${emptyImageFollower}"]`).count()===0,'one undo restores the selected image without restoring the removed paragraph');
 await alice.keyboard.press('ControlOrMeta+z');await alice.locator(`[data-block-id="${emptyImageFollower}"]`).waitFor();
 check(await alice.locator(`[data-block-id="${emptyImageFollower}"]`).textContent()==='','a second undo restores the original empty follower');
 await alice.keyboard.insertText('After the image');
 await alice.waitForFunction(()=>document.querySelector('.blocks-surface').textContent.includes('After the image'));
 check(await image.count()===1,'Enter preserves the image and creates prose');
 const prose=surface(alice).locator('[data-block-id]').filter({hasText:'After the image'});
 await prose.click();await alice.keyboard.press('Home');await alice.keyboard.press('Backspace');
 await alice.waitForFunction(id=>document.querySelector(`[data-image-attachment="${id}"]`)?.hasAttribute('data-block-selected'),id);
 check(await image.count()===1&&await prose.textContent()==='After the image','first Backspace at the following paragraph selects the image without changing prose');
 await saved(alice);check(await charlie.locator(`[data-image-attachment="${id}"]`).count()===1,'selecting an image does not delete it for collaborators');
 await alice.keyboard.press('Backspace');await image.waitFor({state:'hidden'});
 check(await prose.textContent()==='After the image','second Backspace deletes only the selected image');
 await charlie.locator(`[data-image-attachment="${id}"]`).waitFor({state:'hidden'});
 await alice.keyboard.press('ControlOrMeta+z');await ready(alice,id);await ready(charlie,id);
 check(await image.getAttribute('data-block-id')===blockId,'one undo restores the same image after two-step keyboard deletion');
 await imageAction(alice,id,'delete');await alice.locator(`[data-image-attachment="${id}"]`).waitFor({state:'hidden'});
 await alice.keyboard.press('ControlOrMeta+z');await ready(alice,id);await ready(charlie,id);
 check(await image.count()===1,'undo restores image identity and content');
 let releaseImage;
 const imageGate = new Promise(resolve => { releaseImage = resolve; });
 const preparedImagePath = `**/attachments/${id}/image`;
 await alice.route(preparedImagePath, async route => { await imageGate; await route.continue(); });
 await alice.route('**/attachment-access', route => route.abort());
 try {
   await saved(alice);await alice.reload();await image.waitFor();
   check(await image.locator('img').count() === 1 &&
     correctRatio(await imageGeometry(alice,id),600,240),
   'reload starts the prepared image request and reserves its ratio before bytes arrive');
   check(await image.locator('[role=progressbar]').count() === 0,
     'normal image loading does not show the upload preparation overlay');
 } finally { releaseImage(); }
 await ready(alice,id);
 await alice.unroute(preparedImagePath);
 await alice.unroute('**/attachment-access');
 // Persisted dimensions from the document response take priority before image
 // access, including when a block came from an older image-v1 writer.
 await alice.route('**/api/documents/welcome',async route=>{
   const response=await route.fetch(),body=await response.json();
   check(body.image_dimensions?.[id]?.width===600&&body.image_dimensions?.[id]?.height===240,'document responses include prepared image dimensions');
   await route.fulfill({response,json:body});
 });
 await saved(alice);await alice.reload();await ready(alice,id);await alice.unroute('**/api/documents/welcome');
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
 await alice.route('**/attachment-access',route=>route.abort());
 await alice.route(preparedImagePath,route=>route.abort());
 await alice.reload();
 await alice.locator(`[data-image-attachment="${id}"][data-image-status="failed"]`).waitFor();
 await alice.unroute(preparedImagePath);
 await alice.unroute('**/attachment-access');await alice.evaluate(()=>window.dispatchEvent(new Event('online')));await ready(alice,id);
 check(await alice.locator(`[data-image-attachment="${id}"] img`).getAttribute('src')===source,'reconnect restores attachment access');
 await saved(alice);
 await alice.screenshot({path:join(directory,'image-desktop.png'),fullPage:true});
 await alice.setViewportSize({width:390,height:844});await alice.locator(`[data-image-attachment="${id}"]`).scrollIntoViewIfNeeded();
 check(await alice.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'image fits mobile width');
 await alice.screenshot({path:join(directory,'image-mobile.png')});await alice.setViewportSize({width:1440,height:1000});
 // A very wide image must not inherit the loading label's minimum height.
 const panorama=join(directory,'panorama.png');await writeFile(panorama,testPng(600,60));
 let releasePanorama;
 const panoramaGate=new Promise(resolve=>{releasePanorama=resolve;});
 await alice.route('**/attachments/*/content',async route=>{if(route.request().method()==='PUT')await panoramaGate;await route.continue();});
 await surface(alice).click();await alice.keyboard.press('ControlOrMeta+End');await alice.keyboard.press('Enter');
 const panoramaChooser=alice.waitForEvent('filechooser');await chooseBlockType(alice,'image');await(await panoramaChooser).setFiles(panorama);
 const uploadingWide=alice.locator('[data-image-status="uploading"]').last();await uploadingWide.waitFor();
 const wideId=await uploadingWide.getAttribute('data-image-attachment');
 const wide=alice.locator(`[data-image-attachment="${wideId}"]`);
 check(correctRatio(await imageGeometry(alice,wideId),600,60),'a wide uploading image keeps its shallow desktop ratio');
 await alice.setViewportSize({width:390,height:844});await wide.scrollIntoViewIfNeeded();
 const narrowWide=await imageGeometry(alice,wideId);
 check(correctRatio(narrowWide,600,60)&&narrowWide.height<40,'a wide narrow-screen placeholder has no artificial minimum height');
 let rejectPanorama=true;
 await alice.route(`**/attachments/${wideId}/image`,async route=>{if(rejectPanorama&&route.request().method()==='GET')await route.abort();else await route.continue();});
 releasePanorama();
 await wide.locator('.blocks-image-error').waitFor();
 check(await wide.getByRole('button',{name:'Try again',exact:true}).evaluate(button=>{const block=button.closest('[data-image-attachment]').getBoundingClientRect(),r=button.getBoundingClientRect();return r.top>=block.top&&r.bottom<=block.bottom;}),'a shallow failed image still exposes its complete retry control');
 rejectPanorama=false;await wide.getByRole('button',{name:'Try again',exact:true}).click();
 await ready(alice,wideId);await alice.unroute(`**/attachments/${wideId}/image`);await alice.unroute('**/attachments/*/content');
 check(Math.abs((await imageGeometry(alice,wideId)).blockHeight-narrowWide.blockHeight)<1,'a wide image does not shift surrounding blocks when its pixels arrive');
 await imageAction(alice,wideId,'delete');await alice.setViewportSize({width:1440,height:1000});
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
 // Cancelling a native picker keeps the slash source literal and its menu dismissed.
 await surface(alice).focus();await alice.keyboard.press('ControlOrMeta+End');
 await surface(alice).locator('[data-block-id]').last().scrollIntoViewIfNeeded();
 await alice.keyboard.press('Enter');await alice.keyboard.type('/image');
 await alice.locator('[data-command-id="image"]').waitFor();await alice.locator('[data-command-id="image"]').scrollIntoViewIfNeeded();
 const beforeCancel = await surface(alice).evaluate(el => document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state.text);
 const beforeCancelScroll = await documentScroll(alice);
 check(beforeCancelScroll.y > 0, 'picker cancellation regression starts from a scrolled document');
 const cancelledChooser=alice.waitForEvent('filechooser');await alice.locator('[data-command-id="image"]').click();const cancelledPicker=await cancelledChooser;
 await alice.waitForTimeout(200);check(await alice.locator('[data-command-menu]').count()===0,'slash menu remains closed during a pending picker');
 await cancelledPicker.setFiles([]);await alice.waitForTimeout(200);
 check(await alice.locator('[data-command-menu]').count()===0,'cancelling the picker does not reactivate the slash menu');
 check(await surface(alice).evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state.text)===beforeCancel,'cancelling preserves the literal trigger and document');
 const afterCancelScroll = await documentScroll(alice);
 check(afterCancelScroll.x === beforeCancelScroll.x && afterCancelScroll.y === beforeCancelScroll.y,
   'cancelling the picker preserves document scroll');
 await surface(alice).focus();await alice.keyboard.press('ArrowLeft');await alice.keyboard.press('ArrowRight');await alice.waitForTimeout(150);
 check(await alice.locator('[data-command-menu]').count()===0,'moving back into the cancelled image trigger does not reopen insertion');
 // Typed image insertion captures a stable before/after reference through file selection.
 const typedTarget=await surface(alice).locator('[data-block-id]').first().getAttribute('data-block-id');
 for(const after of [false,true]){
  const parent=after?'insert':'insert-before',beforeIds=await surface(alice).locator('[data-block-id]').evaluateAll(elements=>elements.map(el=>el.dataset.blockId));
  const originalTarget=await surface(alice).locator(`[data-block-id="${typedTarget}"]`).innerHTML();
  await surface(alice).locator(`[data-block-id="${typedTarget}"]`).hover();await alice.locator(`[data-block-rail="${typedTarget}"] [data-drag-handle]`).click();
  await alice.locator(`[data-command-id="${parent}"]`).hover();await alice.locator('[data-menu-depth="1"]').waitFor();
  const choose=alice.waitForEvent('filechooser');await alice.locator(`[data-command-id="${parent}:image"]`).click();await(await choose).setFiles(file);
  await alice.waitForFunction(expected=>document.querySelectorAll('.blocks-surface [data-block-id]').length===expected,beforeIds.length+1);
  const ids=await surface(alice).locator('[data-block-id]').evaluateAll(elements=>elements.map(el=>el.dataset.blockId));
  const inserted=ids.find(id=>!beforeIds.includes(id)),referenceIndex=ids.indexOf(typedTarget);
  check(ids.indexOf(inserted)===referenceIndex+(after?1:-1),'typed image insertion respects the requested side');
  check(await surface(alice).locator(`[data-block-id="${typedTarget}"]`).innerHTML()===originalTarget,'typed image insertion preserves its reference content');
  const attachment=await alice.locator(`[data-block-id="${inserted}"]`).getAttribute('data-image-attachment');await ready(alice,attachment);await saved(alice);
  await imageAction(alice,attachment,'delete');await saved(alice);
 }
 const api=await request.newContext({baseURL,extraHTTPHeaders:{'X-Ourdocs-Request':'1'}});
 await api.post('/api/login',{data:{username:'alice',password:'Ourdocs123!'}});
 const doc=await(await api.get('/api/documents/welcome')).json();
 check(doc.content.schema_version===7,'images require schema 7');
 check((await api.put('/api/documents/welcome/state',{data:{...doc.content,schema_version:6}})).status()===400,'old writers cannot overwrite image documents');
 const outsider=await request.newContext({baseURL,extraHTTPHeaders:{'X-Ourdocs-Request':'1'}});await outsider.post('/api/login',{data:{username:'bob',password:'Ourdocs123!'}});
 check((await outsider.get(`/api/documents/welcome/attachments/${id}/image`)).status()===404,'nonmembers cannot read image bytes');
 await api.dispose();await outsider.dispose();
 // Native File.type can follow a renamed extension or be empty. The reservation
 // must describe the bytes that the backend independently validates.
 for(const fixture of [
  {name:'renamed-webp.png',mimeType:'image/png',buffer:webpFixtures[0],expected:'image/webp'},
  {name:'renamed-png.jpg',mimeType:'image/jpeg',buffer:sample,expected:'image/png'},
  {name:'untyped-image.png',mimeType:'',buffer:sample,expected:'image/png'},
 ]){
  // Start at the visible beginning so the new paragraph and picker action fit in the pane.
  await surface(alice).focus();await alice.keyboard.press('ControlOrMeta+Home');
  const [response] = await Promise.all([
    alice.waitForResponse(response => response.request().method() === 'POST' &&
      new URL(response.url()).pathname === '/api/documents/welcome/attachments'),
    (async () => {
      const [picker] = await Promise.all([
        alice.waitForEvent('filechooser'),
        chooseBlockType(alice, 'image'),
      ]);
      await picker.setFiles(fixture);
    })(),
  ]);
  const attachment = await response.json();
  check(response.request().postDataJSON().content_type===fixture.expected,'reservation identifies actual bytes for '+fixture.name);
  check(response.status()===201&&attachment.filename===fixture.name,'renamed image preserves its original filename');
  await ready(alice,attachment.id);await ready(charlie,attachment.id);await saved(alice);
  check(await alice.locator(`[data-image-attachment="${attachment.id}"] img`).evaluate(img=>img.complete&&img.naturalWidth>0),'renamed image uploads, decodes and loads for '+fixture.name);
 }
 // A compact image keeps its own pixel area, with space for the control row.
 const tinyImage = {name:'small-diagram.png', mimeType:'image/png', buffer:testPng(40, 24)};
 let releaseTinyUpload;
 const tinyUpload = new Promise(resolve => { releaseTinyUpload = resolve; });
 await alice.route('**/attachments/*/content', async route => {
   if (route.request().method() === 'PUT') await tinyUpload;
   await route.continue();
 });
 await surface(alice).focus();
 await alice.keyboard.press('ControlOrMeta+Home');
 await insertImage(alice, tinyImage);
 const tiny = alice.locator('[data-image-status="uploading"]').last();
 await tiny.waitFor();
 const tinyId = await tiny.getAttribute('data-image-attachment');
 const tinyBlock = alice.locator(`[data-image-attachment="${tinyId}"]`);
 const tinyPixels = tinyBlock.locator('img');
 await tinyPixels.evaluate(img => img.decode());
 const tinyPending = await imageGeometry(alice, tinyId);
 await charlie.locator(`[data-image-attachment="${tinyId}"]`).waitFor();
 const peerPending = await imageGeometry(charlie, tinyId);
 check(tinyPending.width === 40 && tinyPending.height === 24 && peerPending.width === 40 && peerPending.height === 24,
   'the uploader and collaborator reserve the intrinsic size of a small image');
 releaseTinyUpload();
 await ready(alice, tinyId);
 await saved(alice);
 await alice.unroute('**/attachments/*/content');
 check((await imageGeometry(alice, tinyId)).blockHeight === tinyPending.blockHeight,
   'loading a small image preserves the reserved block height');

 for (const viewportWidth of [1440, 390]) {
   await alice.setViewportSize({width: viewportWidth, height: viewportWidth === 390 ? 844 : 1000});
   await tinyBlock.scrollIntoViewIfNeeded();
   await tinyBlock.hover();
   check(await tinyBlock.evaluate(block => {
     const image = block.querySelector('img');
     const imageRect = image.getBoundingClientRect();
     return imageRect.width === image.naturalWidth && imageRect.height === image.naturalHeight &&
       [...block.querySelectorAll('.blocks-image-actions button')].every(button => {
         const r = button.getBoundingClientRect();
         return r.top > imageRect.bottom && document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2)?.closest('button') === button;
       });
   }), `the small image stays at 40 by 24 with usable actions below it at ${viewportWidth}px`);
   await tinyBlock.screenshot({path:join(directory, `small-image-${viewportWidth}.png`)});
 }
 await alice.setViewportSize({width:1440,height:1000});
 const centeredGutters = await imageGutters(tinyPixels);
 check(await tinyBlock.getAttribute('data-image-alignment') === 'center' &&
   centeredGutters.left > 0 && Math.abs(centeredGutters.left - centeredGutters.right) < 1,
 'the image itself is centered by default even when the control area is wider');
 const tinyBlockId = await tinyBlock.getAttribute('data-block-id');
 await tinyPixels.click();
 await openBlockActions(alice, tinyBlockId);
 await alice.locator('[data-command-id=image-alignment]').hover();
 const alignCenter = alice.getByRole('menuitemradio', {name:'Align center', exact:true});
 await alignCenter.waitFor();
 check(await alignCenter.getAttribute('aria-checked') === 'true', 'the alignment menu marks Center as selected');
 await alice.getByRole('menuitemradio', {name:'Align left', exact:true}).click();
 await alice.locator(`[data-image-attachment="${tinyId}"][data-image-alignment=left]`).waitFor();
 await charlie.locator(`[data-image-attachment="${tinyId}"][data-image-alignment=left]`).waitFor();
 check(Math.abs((await imageGutters(tinyPixels)).left) < 1, 'left alignment anchors the image at the content edge and syncs to collaborators');
 await saved(alice);
 await saved(charlie);
 await tinyPixels.click();
 await openBlockActions(alice, tinyBlockId);
 const highDpi = alice.getByRole('menuitemcheckbox', {name:'HiDPI 2×', exact:true});
 check(await highDpi.getAttribute('aria-checked') === 'false', 'HiDPI starts off');
 await highDpi.click();
 await charlie.locator(`[data-image-attachment="${tinyId}"][data-image-hidpi=true]`).waitFor();
 check(await tinyPixels.evaluate(img => {
   const {width, height} = img.getBoundingClientRect();
   return width === img.naturalWidth / 2 && height === img.naturalHeight / 2;
 }) && Math.abs((await imageGutters(tinyPixels)).left) < 1,
 'HiDPI shows the image at half size and keeps its alignment');
 await saved(alice);
 await stopChildServer(server);await start();await alice.reload();await ready(alice,id);await ready(alice,failedId);await ready(alice,deletedId);
 await ready(alice, tinyId);
 check(await tinyBlock.getAttribute('data-image-hidpi') === 'true' &&
   await tinyPixels.evaluate(img => img.naturalWidth === 40 && img.getBoundingClientRect().width === 20),
 'HiDPI persists across a reload and leaves the original pixels available');
 check(await tinyBlock.getAttribute('data-image-alignment') === 'left', 'alignment survives server restart and reload');
 const touch = await open('alice', {viewport:{width:390,height:844}, isMobile:true, hasTouch:true});
 await ready(touch, tinyId);
 const touchImage = touch.locator(`[data-image-attachment="${tinyId}"]`);
 check(await touchImage.locator('.blocks-image-actions').evaluate(actions =>
   getComputedStyle(actions).opacity === '1' &&
     [...actions.querySelectorAll('button')].every(button => button.offsetWidth >= 44 && button.offsetHeight >= 44),
 ), 'small-image actions are visible and remain at least 44 pixels on touch');
 await touchImage.getByRole('button',{name:'View image',exact:true}).tap();
 const viewer = touch.locator('[data-image-viewer]:modal[data-viewer-ready="true"]');
 await viewer.waitFor();
 await viewer.getByRole('button',{name:'Actual size',exact:true}).tap();
 check(await viewer.locator('[data-viewer-image]').evaluate(img =>
   img.naturalWidth === 40 && Math.abs(img.getBoundingClientRect().width - 40) < 0.1,
 ),
   'the viewer can still show the HiDPI image at its original size');
 check(errors.length===0,'no browser exceptions: '+errors.join('; '));
 console.log(`Image blocks passed (${assertions} assertions${process.env.OURDOCS_FORCE_FALLBACK==='1'?'; compatibility':''}). Evidence: ${directory}`);
}catch(error){console.error(log);console.error(network);for(const context of contexts)for(const page of context.pages()){console.error(await page.locator('body').innerText());console.error(await page.locator('[data-image-attachment]').evaluateAll(elements=>elements.map(el=>({id:el.dataset.imageAttachment,status:el.dataset.imageStatus,html:el.innerHTML}))));console.error('errors',errors);await page.screenshot({path:join(directory,'failure-'+contexts.indexOf(context)+'.png'),fullPage:true});}throw error;}finally{await writeFile(join(directory,'server.log'),log);for(const context of contexts)await context.close();await closeBrowser(browser);if(server)await stopChildServer(server);}
