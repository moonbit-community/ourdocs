import { writeEditorCss } from './editor-css.mjs';
import { changeAccountLanguage } from './browser-account-preferences.mjs';
import assert from 'node:assert/strict';
import {spawn,spawnSync} from 'node:child_process';
import {mkdir,mkdtemp,copyFile} from 'node:fs/promises';
import {join,resolve} from 'node:path';
import {chromium,webkit} from 'playwright';
import {syntaxAssets} from './syntax-assets.mjs';
import {shellAssets} from './shell-assets.mjs';
import {stopChildServer,closeBrowser} from './browser-test-cleanup.mjs';

const root=resolve(import.meta.dirname,'..');
await mkdir(join(root,'.preview'),{recursive:true});
const directory=await mkdtemp(join(root,'.preview/save-feedback-')),assets=join(directory,'public');
await mkdir(assets);await syntaxAssets(assets);
for(const file of ['index.html','styles.css','favicon.svg','offline-worker.js'])await copyFile(join(root,'frontend/public',file),join(assets,file));
await writeEditorCss(root, assets);
await copyFile(join(root,'_build/js/release/build/ourdocs/frontend/main/main.js'),join(assets,'app.js'));
await shellAssets(assets);
const port=process.env.OURDOCS_SAVE_FEEDBACK_PORT||'4547',base='http://127.0.0.1:'+port;
const env={...process.env,OURDOCS_DB:join(directory,'data.sqlite'),OURDOCS_ASSETS:assets,OURDOCS_PORT:port,OURDOCS_ORIGIN:base};
assert.equal(spawnSync(join(root,'_build/native/release/build/ourdocs/backend/seed/seed.exe'),[],{env,encoding:'utf8'}).status,0);
let server,log='',assertions=0;
const browser=await {chromium,webkit}[process.env.OURDOCS_BROWSER||'chromium'].launch({headless:true});
const context=await browser.newContext({viewport:{width:1440,height:1000},serviceWorkers:'block',reducedMotion:'reduce'});
await context.addInitScript(()=>{
  const Native=window.WebSocket;window.holdSaveAcks=false;window.saveAcks=[];window.saveSockets=[];
  window.WebSocket=class extends Native{
    constructor(...args){super(...args);window.saveSockets.push(this);this.addEventListener('message',event=>{if(window.holdSaveAcks&&new Uint8Array(event.data)[3]===3){event.stopImmediatePropagation();window.saveAcks.push([this,event.data]);}});}
  };
  window.toastAnnouncements=[];
  document.ariaNotify=(message)=>window.toastAnnouncements.push(message);
});
if(process.env.OURDOCS_TOAST_FALLBACK==='1')await context.addInitScript(()=>{delete HTMLElement.prototype.popover;delete document.ariaNotify;});
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const status=page.locator('[data-save-status]'),surface=page.locator('.blocks-surface'),toasts=page.locator('[data-toast-id]');
const saveToast=toasts.filter({hasText:'All changes saved.'});
const check=(value,message)=>{assert.ok(value,message);assertions++;};
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
const show=(id,message,duration=1000,tone='Info')=>page.evaluate(({id,message,duration,tone})=>document.dispatchEvent(new CustomEvent('ourdocs-toast',{detail:JSON.stringify({kind:'show',id,message,duration,tone})})),{id,message,duration,tone});
async function clear(){
  await page.evaluate(()=>{for(const item of document.querySelectorAll('[data-toast-id]'))document.dispatchEvent(new CustomEvent('ourdocs-toast',{detail:JSON.stringify({kind:'dismiss',id:item.dataset.toastId,message:'',duration:0,tone:'Info'})}));});
  await page.waitForFunction(()=>!document.querySelector('[data-toast-id]'));
}
const saved=()=>page.locator('[data-save-status=saved]').waitFor();
async function key(key){
  return page.evaluate(key=>{const event=new KeyboardEvent('keydown',{key:'s',bubbles:true,cancelable:true,ctrlKey:key==='Control',metaKey:key==='Meta'});document.activeElement.dispatchEvent(event);return event.defaultPrevented;},key);
}
try{
  server=spawn(join(root,'_build/native/release/build/ourdocs/backend/server/server.exe'),[],{env,stdio:['ignore','pipe','pipe']});
  for(const stream of [server.stdout,server.stderr])stream.on('data',value=>log+=value);
  for(let i=0;i<100;i++){if(server.exitCode!==null)throw Error(log);try{if((await fetch(base+'/api/health')).ok)break;}catch{}await new Promise(done=>setTimeout(done,100));}
  await page.goto(base+'/documents/welcome');await page.getByLabel('Username or email',{exact:true}).fill('alice');await page.getByLabel('Password',{exact:true}).fill('Ourdocs123!');
  await page.getByRole('button',{name:'Sign in',exact:true}).click();await surface.waitFor();await saved();
  check(await status.count()===1&&await status.locator('svg').count()===1,'one icon and text replace the separate connection and save labels');
  check(await status.innerText()==='All changes saved','the confirmed document uses one saved status');
  check(await page.getByRole('button',{name:'Save now',exact:true}).count()===0,'Save now is removed');
  check(await page.locator('.document-footer').count()===0,'automatic-save footer is removed');
  check(await status.getAttribute('data-tooltip')==='Changes save automatically. Edits sync live with other open copies of this document.','the automatic-save explanation moves to the status tooltip');
  check(await toasts.count()===0,'automatic saves do not produce unsolicited toasts');
  await page.keyboard.press('Tab');await status.focus();await page.locator('[data-ui-tooltip]').filter({visible:true}).waitFor();
  check(await page.locator('[data-ui-tooltip]').filter({visible:true}).innerText()===await status.getAttribute('data-tooltip'),'keyboard focus exposes the save explanation');
  await page.keyboard.press('Escape');await surface.focus();check(await key('Control'),'Control+S suppresses the browser save dialog');
  await saveToast.waitFor();check(await saveToast.getAttribute('data-toast-tone')==='success','confirmed saves show success feedback');
  check(await surface.evaluate(el=>el===document.activeElement),'toast never steals editor focus');
  check(await key('Meta'),'Meta+S suppresses the browser save dialog');await frames();
  check(await toasts.count()===1,'repeating the shortcut updates one toast');
  await page.waitForTimeout(240);
  const placement=await toasts.boundingBox();
  const viewportCenter=await page.evaluate(()=>innerWidth/2);
  check(Math.abs(placement.x+placement.width/2-viewportCenter)<1&&Math.abs(placement.y-24)<1,'toast appears at the top center without shifting the stable scrollbar gutter: '+JSON.stringify({placement,viewportCenter}));
  const alignment=await toasts.evaluate(el=>{
    const bounds=el.getBoundingClientRect(),center=box=>box.top+box.height/2;
    return [...el.querySelectorAll('.ui-toast-icon,.ui-toast-message,.ui-toast-close')].map(child=>Math.abs(center(child.getBoundingClientRect())-center(bounds)));
  });
  check(alignment.every(delta=>delta<.6),'toast icon text and close control are vertically centered');
  await page.screenshot({path:join(directory,'saved-light.png')});
  await page.locator('.document-meta').click();check(await toasts.count()===1,'ordinary page clicks do not dismiss a toast');
  await clear();await surface.focus();await show('pause','Pause while reading',1000);const paused=page.locator('[data-toast-id=pause]');await paused.waitFor();await paused.hover();await page.waitForTimeout(1300);
  check(await paused.count()===1,'hover pauses expiration');
  await paused.getByRole('button').focus();await page.mouse.move(10,10);await page.waitForTimeout(1300);
  check(await paused.count()===1,'keyboard focus pauses expiration');
  await paused.getByRole('button').press('Enter');await paused.waitFor({state:'detached'});
  check(await surface.evaluate(el=>el===document.activeElement),'dismissing the final focused toast returns to the prior editor');
  await show('expires','Temporary feedback',1000);await page.locator('[data-toast-id=expires]').waitFor();await page.locator('[data-toast-id=expires]').waitFor({state:'detached',timeout:4000});check(true,'low-priority feedback expires');
  await show('same','First message',0);await show('same','Replacement message',0);await frames();
  check(await toasts.count()===1&&await toasts.innerText()=== 'Replacement message','same IDs replace content');
  for(const id of ['second','third','fourth'])await show(id,id,0);
  await frames();check(await toasts.count()===3,'the notification stack is bounded');
  await clear();
  await page.emulateMedia({reducedMotion:'no-preference'});
  await show('motion','Animated feedback',0);const motion=page.locator('[data-toast-id=motion]');await motion.waitFor();
  const entry=await motion.evaluate(el=>el.getAnimations().flatMap(animation=>animation.effect.getKeyframes()).map(frame=>({opacity:frame.opacity,translate:frame.translate})));
  check(entry.some(frame=>frame.opacity==='0'||frame.opacity===0)&&entry.some(frame=>frame.translate?.includes('-8px')),'entry motion fades in and settles from a short upward offset');
  await page.waitForTimeout(240);await motion.getByRole('button').click();await page.waitForFunction(()=>document.querySelector('[data-toast-id=motion]')?.hasAttribute('data-closing'));
  check(await motion.count()===1,'exit remains mounted while it fades out');
  await motion.waitFor({state:'detached'});await page.emulateMedia({reducedMotion:'reduce'});
  await page.evaluate(()=>{const dialog=document.createElement('dialog');dialog.id='toast-test-dialog';dialog.textContent='Modal';document.body.append(dialog);dialog.showModal();});
  await show('deferred','Deferred until the dialog closes',1000);await frames();await page.waitForTimeout(1300);
  check(!(await page.locator('#ourdocs-toasts').isVisible()),'modal dialogs suspend toast presentation and expiration');
  await page.evaluate(()=>{document.getElementById('toast-test-dialog').close();document.getElementById('toast-test-dialog').remove();});
  await page.locator('[data-toast-id=deferred]').waitFor();check(true,'deferred feedback appears after the modal closes');await clear();

  await surface.focus();await page.keyboard.press('ControlOrMeta+Home');await page.evaluate(()=>window.holdSaveAcks=true);await page.keyboard.insertText('Pending acknowledgment ');
  await page.locator('[data-save-status=saving]').waitFor();await key('Control');await toasts.waitFor();check(!(await toasts.innerText()).includes('All changes saved'),'pending server acknowledgments never produce a saved claim');
  await page.evaluate(()=>{window.holdSaveAcks=false;for(const [socket,data]of window.saveAcks.splice(0))socket.dispatchEvent(new MessageEvent('message',{data}));});await saved();await clear();
  await page.evaluate(()=>window.holdSaveAcks=true);
  await page.keyboard.press('End');
  for(const char of 'debounced') {
    await page.keyboard.insertText(char);
    await page.waitForTimeout(100);
    check(await status.getAttribute('data-save-status')==='editing'&&await status.innerText()==='Editing','the save indicator stays on Editing during a typing burst');
  }
  check(await page.evaluate(()=>window.saveAcks.length===0),'a typing burst does not send intermediate body updates');
  await page.waitForFunction(()=>window.saveAcks.length===1);
  await page.locator('[data-save-status=saving]').waitFor();
  await page.evaluate(()=>{window.holdSaveAcks=false;for(const [socket,data]of window.saveAcks.splice(0))socket.dispatchEvent(new MessageEvent('message',{data}));});await saved();
  await page.getByRole('button',{name:/^Edit title:/}).click();await page.getByLabel('Document title',{exact:true}).fill('Shortcut saves the title');
  await page.locator('[data-save-status=unsaved]').waitFor();check(await status.innerText()==='Unsaved changes','an unsaved title is included in the single document status');
  await key('Meta');await toasts.waitFor();check(!(await toasts.innerText()).includes('All changes saved'),'a pending title never produces a saved claim');
  await page.getByRole('button',{name:'Edit title: Shortcut saves the title',exact:true}).waitFor();await saved();check(true,'the save shortcut uses the existing title save flow');
  await clear();await context.setOffline(true);await page.evaluate(()=>{for(const socket of window.saveSockets)socket.close();});await page.locator('[data-save-status=offline]').waitFor();
  await surface.focus();await page.keyboard.insertText(' Offline edits ');await page.waitForFunction(()=>document.querySelector('[data-body-local-status]')?.dataset.bodyLocalStatus==='saved');
  await key('Control');await toasts.waitFor();check((await toasts.innerText()).includes("You're offline")&&!(await toasts.innerText()).includes('All changes saved'),'offline feedback distinguishes local recovery from server persistence');
  check(!(await status.innerText()).includes('All changes saved'),'the combined status never reports saved while disconnected');
  await context.setOffline(false);await key('Control');await saved();await clear();
  const failure=page.locator('[data-toast-id="document-save-error:welcome"]');
  for(const width of [1440,375]){
    await page.setViewportSize({width,height:850});
    await page.evaluate(()=>window.saveSockets.findLast(socket=>socket.readyState===WebSocket.OPEN && socket.onclose)?.dispatchEvent(new CloseEvent('close',{code:1007})));
    await page.locator('[data-save-status=error]').waitFor({state:'attached',timeout:5000});
    await failure.waitFor({timeout:5000});
    check(await failure.getAttribute('data-toast-tone')==='error'&&await status.isHidden(),
      'a save failure shows a toast and avoids an inline error at '+width+'px');
    await failure.getByRole('button',{name:'Retry saving',exact:true}).click();
    await page.locator('[data-save-status=saved]').waitFor({state:'attached'});
    await failure.waitFor({state:'detached'});
    const recovered=page.locator('[data-save-status=saved]');
    await recovered.waitFor({state:width>520?'visible':'attached',timeout:5000});
    check(await recovered.isVisible()===(width>520),'inline save status visibility matches the viewport at '+width+'px');
  }
  await page.setViewportSize({width:1440,height:1000});
  await changeAccountLanguage(page, 'zh');await page.waitForFunction(()=>document.documentElement.lang.startsWith('zh'));
  await surface.focus();await key('Meta');await toasts.waitFor();check(await toasts.locator('.ui-toast-message').innerText()==='所有修改已保存。','shortcut feedback is localized');
  check(await status.innerText()==='所有修改已保存','the combined status is localized');
  await page.evaluate(()=>document.documentElement.dataset.theme='dark');await frames();check(await toasts.evaluate(el=>getComputedStyle(el).backgroundColor)==='rgb(41, 41, 41)','toasts use the shared dark overlay surface');
  await page.screenshot({path:join(directory,'saved-dark.png')});
  await page.setViewportSize({width:390,height:844});await frames();const box=await toasts.boundingBox();
  const header=await page.locator('.workspace-topbar').boundingBox();
  check(box.x>=0&&box.x+box.width<=390&&box.y>header.y+header.height&&box.y+box.height<=844,'mobile feedback fits below navigation and stays inside the viewport');
  await page.screenshot({path:join(directory,'mobile.png')});
  check(errors.length===0,'no browser errors: '+errors.join('; '));
  console.log('Save feedback and toast framework passed ('+assertions+' assertions). Evidence: '+directory);
}finally{await context.close();await closeBrowser(browser);if(server)await stopChildServer(server);}
