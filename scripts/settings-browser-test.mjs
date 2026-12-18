import { writeEditorCss } from './editor-css.mjs';
import assert from 'node:assert/strict';
import {spawn,spawnSync} from 'node:child_process';
import {mkdir,mkdtemp,copyFile,writeFile} from 'node:fs/promises';
import {resolve,join} from 'node:path';
import {DatabaseSync} from 'node:sqlite';
import {existsSync,readFileSync} from 'node:fs';
import {chromium,request} from 'playwright';
import {syntaxAssets} from './syntax-assets.mjs';
import {shellAssets} from './shell-assets.mjs';
import {closeBrowser,stopChildServer} from './browser-test-cleanup.mjs';
const root=resolve(import.meta.dirname,'..'),directory=await mkdtemp(join(root,'.preview/settings-')),assets=join(directory,'public'),mail=join(directory,'mail');await mkdir(assets);await syntaxAssets(assets);
for(const file of ['index.html','styles.css','favicon.svg','offline-worker.js'])await copyFile(join(root,'frontend/public',file),join(assets,file));
await writeEditorCss(root, assets);await copyFile(join(root,'_build/js/release/build/ourdocs/frontend/main/main.js'),join(assets,'app.js'));await shellAssets(assets);
const port=Number(process.env.OURDOCS_SETTINGS_PORT||4552),baseURL='http://127.0.0.1:'+port,env={...process.env,OURDOCS_DB:join(directory,'data.sqlite'),OURDOCS_ASSETS:assets,OURDOCS_PORT:String(port),OURDOCS_MAIL_TRANSPORT:'file',OURDOCS_MAIL_DIR:mail,OURDOCS_ORIGIN:baseURL};
const dependencies=join(root,'.preview/editor-ci-deps');if(process.platform==='linux'&&existsSync(join(dependencies,'root'))){const arch=process.arch==='arm64'?'aarch64-linux-gnu':'x86_64-linux-gnu';env.LD_LIBRARY_PATH=[join(dependencies,'root/usr/lib',arch),join(dependencies,'root/lib',arch),env.LD_LIBRARY_PATH].filter(Boolean).join(':');env.FONTCONFIG_FILE=join(dependencies,'fonts.conf');}
for(const [key,tool]of [['OURDOCS_FFMPEG','ffmpeg'],['OURDOCS_FFPROBE','ffprobe']]){if(env[key])continue;const bundled=join(dependencies,'root/usr/bin',tool);if(process.platform==='linux'&&existsSync(bundled)){env[key]=bundled;env.OURDOCS_IMAGE_LIBRARY_PATH=readFileSync(join(dependencies,'library-path'),'utf8').trim();}else{const found=spawnSync('which',[tool],{encoding:'utf8'});assert.equal(found.status,0,tool+' is required');env[key]=found.stdout.trim();}}
assert.equal(spawnSync(join(root,'_build/native/release/build/ourdocs/backend/seed/seed.exe'),[],{env,encoding:'utf8'}).status,0);
const browser=await (process.env.OURDOCS_SETTINGS_BROWSER==='webkit'?(await import('playwright')).webkit:chromium).launch({headless:true,env}),contexts=[],errors=[];let server,log='',checks=0;const check=(value,message)=>{assert.ok(value,message);checks++;};
async function pageFor(){const context=await browser.newContext({serviceWorkers:'block',viewport:{width:1440,height:1000},reducedMotion:'reduce'});contexts.push(context);const page=await context.newPage();page.on('pageerror',error=>errors.push(error.message));return page;}
async function spaceSettingsGeometry(page, fieldId) {
 return page.locator('.settings-page').evaluate((section, id) => {
  const box = el => {
   const {x, y, width, height} = el.getBoundingClientRect();
   return [x, y + window.scrollY, width, height];
  };
  const field = section.querySelector('#' + id);
  const {x, width, height} = field.getBoundingClientRect();
  return {
   header: ['h1', '.settings-intro', '.settings-tabs'].map(selector => box(section.querySelector(selector))),
   field: [x, width, height, getComputedStyle(field).borderColor],
  };
 }, fieldId);
}
try{
 server=spawn(join(root,'_build/native/release/build/ourdocs/backend/server/server.exe'),[],{env,stdio:['ignore','pipe','pipe']});for(const stream of [server.stdout,server.stderr])stream.on('data',data=>log+=data);
 for(let i=0;i<100;i++){if(server.exitCode!==null)throw Error(log);try{if((await fetch(baseURL+'/api/health')).ok)break;}catch{}await new Promise(done=>setTimeout(done,100));}


 const page=await pageFor();await page.goto(baseURL+'/login');await page.getByLabel('Username or email',{exact:true}).fill('alice');await page.getByLabel('Password',{exact:true}).fill('Ourdocs123!');await page.getByRole('button',{name:'Sign in',exact:true}).click();await page.getByRole('heading',{name:'Product & Design',exact:true}).waitFor();
 const headers={'X-Ourdocs-Request':'1'},api=page.context().request;
 const success=text=>page.getByRole('region',{name:'Notifications',exact:true}).locator('[data-toast-tone="success"]').getByText(text,{exact:true});
 await page.locator('#account-menu-trigger').click();await page.getByRole('menuitem',{name:'Personal settings',exact:true}).click();await page.getByLabel('Display name',{exact:true}).waitFor();check(page.url().endsWith('/settings/profile'),'profile is reachable from the user avatar');
 check(await page.locator('select').count()===0,'settings use custom pickers without native select widgets');
 await page.getByLabel('Display name',{exact:true}).fill('Alice Studio');await page.getByLabel('About you',{exact:true}).fill('Notes, decisions, and ideas.');
 const settingsPath='**/api/account/settings';
 await page.route(settingsPath,route=>route.fulfill({status:400,json:{error:'account.invalid.settings'}}));
 await page.getByRole('button',{name:'Save changes',exact:true}).click();
 await page.getByRole('alert').getByText('Check your name and preferences, then try again.',{exact:true}).waitFor();
 check(await success('Changes saved.').count()===0,'a rejected profile save keeps its inline error and emits no success toast');
 await page.unroute(settingsPath);
 await page.getByRole('button',{name:'Save changes',exact:true}).click();await success('Changes saved.').waitFor();check((await page.locator('.user-info').innerText()).includes('Alice Studio'),'profile save updates the signed-in identity');
 const avatar=await page.evaluate(()=>{const c=document.createElement('canvas');c.width=c.height=32;const x=c.getContext('2d');x.fillStyle='#4777cc';x.fillRect(0,0,32,32);return c.toDataURL('image/png').split(',')[1];});
 await page.locator('#avatar-file').setInputFiles({name:'profile.png',mimeType:'image/png',buffer:Buffer.from(avatar,'base64')});await page.getByRole('button',{name:'Use this photo',exact:true}).waitFor();check(await page.getByAltText('New profile photo preview',{exact:true}).count()===1,'avatar upload shows a local preview');await page.getByRole('button',{name:'Use this photo',exact:true}).click();await page.waitForFunction(()=>document.querySelector('.user-avatar img')?.complete&&document.querySelector('.user-avatar img')?.naturalWidth>0);check(true,'validated avatar loads from authenticated storage');
 await success('Profile photo updated.').waitFor();
 await page.screenshot({path:join(directory,'profile-desktop.png'),fullPage:true,animations:'disabled'});
 await page.getByRole('link',{name:'Preferences',exact:true}).click();
 const emailMentions=page.getByRole('checkbox',{name:'Email me about missed mentions'});
 await emailMentions.waitFor();check(await emailMentions.isDisabled(),'accounts without a verified address cannot turn on digests');
 const verifiedFixture=new DatabaseSync(env.OURDOCS_DB);
 try{verifiedFixture.exec("PRAGMA busy_timeout=5000; INSERT INTO account_profiles(user_id,email,verified_at) VALUES('alice','settings@example.test',unixepoch());");}finally{verifiedFixture.close();}
 await page.reload();await emailMentions.waitFor();check(await emailMentions.isEnabled()&&!await emailMentions.isChecked(),'verified accounts can opt in and default to off');
 await emailMentions.check();
 const timezone=page.getByRole('button',{name:'Time zone',exact:true});await timezone.press('ArrowDown');
 const timezoneSearch=page.getByRole('combobox',{name:'Search cities or time zones',exact:true});await timezoneSearch.fill('no-such-timezone');await page.getByText('No matching time zones',{exact:true}).waitFor();
 await timezoneSearch.fill('Shanghai');await page.getByRole('option',{name:'Asia/Shanghai',exact:true}).waitFor();
 await timezoneSearch.press('Enter');await timezone.getByText('Asia/Shanghai',{exact:true}).waitFor();check(await timezone.evaluate(el=>el===document.activeElement),'search selects a time zone and restores focus');
 await page.getByRole('button',{name:'Dark',exact:true}).click();await page.getByRole('button',{name:'Save changes',exact:true}).click();await page.waitForFunction(()=>document.documentElement.dataset.theme==='dark');await success('Changes saved.').waitFor();check(true,'appearance is applied after saving');
 check(await page.evaluate(()=>window[Symbol.for('ourdocs.timezone')])==='Asia/Shanghai','selected time zone is applied to date rendering');check(await page.locator('html').evaluate(el=>getComputedStyle(el).colorScheme)==='dark','browser chrome receives the dark color scheme');
 await page.screenshot({path:join(directory,'preferences-dark-desktop.png'),fullPage:true,animations:'disabled'});await page.reload();await page.getByRole('button',{name:'Dark',exact:true}).waitFor();check(await page.getByRole('button',{name:'Dark',exact:true}).getAttribute('aria-pressed')==='true','appearance preference survives reload');
 check(await emailMentions.isChecked(),'missed mention email preference survives reload');
 await page.locator('#settings-language-trigger').click();await page.getByRole('option',{name:'中文',exact:true}).click();await page.getByRole('button',{name:'Save changes',exact:true}).click();await page.getByRole('heading',{name:'个人设置',exact:true}).waitFor();check(await page.locator('html').getAttribute('lang')==='zh-CN','saved language applies across the app');
 await page.getByRole('region',{name:'通知',exact:true}).getByText('更改已保存。',{exact:true}).waitFor();
 await page.locator('#settings-language-trigger').click();await page.getByRole('option',{name:'English',exact:true}).click();await page.getByRole('button',{name:'保存更改',exact:true}).click();await page.getByRole('heading',{name:'Personal settings',exact:true}).waitFor();
 await page.setViewportSize({width:390,height:844});await page.screenshot({path:join(directory,'preferences-dark-mobile.png'),fullPage:true,animations:'disabled'});check(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'settings fit a mobile viewport');await page.setViewportSize({width:1440,height:1000});
 const other=await request.newContext({baseURL,extraHTTPHeaders:headers});assert.equal((await other.post('/api/login',{data:{username:'alice',password:'Ourdocs123!'}})).status(),200);

 const accountTrigger=page.locator('#account-menu-trigger');
 const themeGroup=page.getByRole('group',{name:'Appearance',exact:true}).filter({has:page.getByRole('menuitemradio')});
 const themeChoice=name=>themeGroup.getByRole('menuitemradio',{name,exact:true});
 const quickSaved=()=>page.waitForResponse(r=>r.url().endsWith('/api/account/preferences')&&r.request().method()==='PUT');
 const themeState=(appearance,theme)=>page.waitForFunction(([appearance,theme])=>
  document.documentElement.dataset.appearance===appearance&&document.documentElement.dataset.theme===theme,[appearance,theme]);
 check(await page.locator('.workspace-topbar .ui-select').count()===0,'the workspace header has no preference pickers');
 const dismissToast=label=>page.locator('.ui-toast').filter({hasText:label}).getByRole('button',{name:'Dismiss notification',exact:true});
 for(const button of await dismissToast('Changes saved.').all())await button.click();
 await page.emulateMedia({colorScheme:'light'});
 await accountTrigger.press('ArrowDown');await themeChoice('Dark').waitFor();
 check(await themeChoice('Dark').getAttribute('aria-checked')==='true','the menu marks the saved theme');
 await page.screenshot({path:join(directory,'account-menu-dark.png'),animations:'disabled'});
 for(let i=0;i<3;i++)await page.keyboard.press('ArrowDown');
 await themeChoice('Light').and(page.locator('[data-active="true"]')).waitFor();
 const lightSaved=quickSaved();
 await themeGroup.evaluate(group=>{
  const menu=group.closest('[role="menu"]');
  // Dispatch all keys before a render to cover rapid keyboard navigation.
  for(const key of ['ArrowRight','ArrowLeft','Enter']){
   menu.dispatchEvent(new KeyboardEvent('keydown',{key,bubbles:true,cancelable:true}));
  }
 });
 const lightResponse=await lightSaved;
 assert.deepEqual(lightResponse.request().postDataJSON(),{field:'appearance',value:'light'});
 assert.equal(lightResponse.status(),200);await themeState('light','light');
 await accountTrigger.and(page.locator(':focus')).waitFor();
 check(!await themeGroup.isVisible(),'keyboard selection closes the menu and restores focus');
 await accountTrigger.click();await themeChoice('Light').waitFor();
 check(await themeChoice('Light').getAttribute('aria-checked')==='true','the new selection is reflected in the menu');
 await page.route('**/api/account/preferences',route=>route.fulfill({status:500,json:{error:'server'}}));
 await themeChoice('Dark').click();
 await page.getByText('Could not change the theme. Try again.',{exact:true}).waitFor();
 await themeState('light','light');
 await dismissToast('Could not change the theme. Try again.').click();
 await page.unroute('**/api/account/preferences');
 await page.setViewportSize({width:390,height:844});await page.emulateMedia({colorScheme:'dark'});
 await accountTrigger.click();await themeChoice('System').waitFor();
 const bounds=await themeGroup.boundingBox();check(bounds.x>=0&&bounds.x+bounds.width<=390,'theme choices fit a narrow viewport');
 await page.screenshot({path:join(directory,'account-menu-mobile.png'),animations:'disabled'});
 const systemSaved=quickSaved();await themeChoice('System').click();
 assert.equal((await systemSaved).status(),200);await themeState('system','dark');
 await page.emulateMedia({colorScheme:'light'});await themeState('system','light');
 await page.setViewportSize({width:1440,height:1000});await page.reload();await themeState('system','light');
 await accountTrigger.click();await themeChoice('System').waitFor();
 check(await themeChoice('System').getAttribute('aria-checked')==='true','system appearance survives reload');
 await page.keyboard.press('Escape');
 const savedSettings=await (await api.get(baseURL+'/api/account/settings')).json();
 check(savedSettings.appearance==='system'&&savedSettings.timezone==='Asia/Shanghai'&&savedSettings.language==='en','the appearance shortcut preserves other preferences');
 await emailMentions.uncheck();await page.getByRole('button',{name:'Save changes',exact:true}).click();
 await success('Changes saved.').waitFor();check((await (await api.get(baseURL+'/api/account/settings')).json()).email_missed_mentions===false,'email can be turned back off');
 const gutter=await page.evaluate(()=>({main:getComputedStyle(document.querySelector('.main-panel')).scrollbarGutter,picker:getComputedStyle(document.querySelector('.ui-select-list')).scrollbarGutter}));check(gutter.main==='stable'&&gutter.picker==='auto','the main panel reserves a stable gutter while compact pickers keep symmetric insets');
 await page.getByRole('link',{name:'Security',exact:true}).click();await page.getByRole('button',{name:'Sign out other devices',exact:true}).click();await success('Other devices have been signed out.').waitFor();check((await other.get('/api/me')).status()===401,'revoke other devices invalidates the other session');await other.dispose();
 await page.getByLabel('Current password',{exact:true}).fill('wrong');await page.getByLabel('New password',{exact:true}).fill('NewSettingsPassword123!');await page.getByLabel('Confirm new password',{exact:true}).fill('NewSettingsPassword123!');await page.getByRole('button',{name:'Change password',exact:true}).click();await page.getByText('The current password is incorrect.',{exact:true}).waitFor();check(true,'incorrect current password has actionable feedback');await page.getByLabel('Current password',{exact:true}).fill('Ourdocs123!');await page.getByRole('button',{name:'Change password',exact:true}).click();await success('Password changed. This device stays signed in.').waitFor();check((await api.get(baseURL+'/api/me')).status()===200,'password change preserves the current device');
 await page.getByRole('button',{name:'Switch space',exact:true}).click();await page.getByRole('link',{name:'Space settings',exact:true}).click();await page.getByLabel('Space name',{exact:true}).waitFor();await page.getByLabel('Space name',{exact:true}).fill('Product Studio');await page.getByLabel('Description (optional)',{exact:true}).fill('A shared home for planning and notes.');await page.getByRole('button',{name:'📚',exact:true}).click();await page.getByRole('button',{name:'Green',exact:true}).click();await page.getByRole('button',{name:'Save changes',exact:true}).click();await page.waitForFunction(()=>document.querySelector('.space-trigger-name')?.textContent==='Product Studio');await success('Changes saved.').waitFor();check(true,'renaming a space updates its trigger immediately');
 await page.screenshot({path:join(directory,'space-settings-desktop.png'),fullPage:true,animations:'disabled'});
 const member=await request.newContext({baseURL,extraHTTPHeaders:headers});await member.post('/api/login',{data:{username:'charlie',password:'Ourdocs123!'}});check((await member.put('/api/spaces/product/settings',{data:{name:'Forbidden',description:'',icon:'',color:'auto'}})).status()===403,'ordinary members cannot edit space details');
 const invalid=await api.put(baseURL+'/api/account/settings',{headers,data:{display_name:'Alice Studio',language:'en',timezone:'Invalid/Zone',appearance:'dark',bio:''}});check(invalid.status()===400,'invalid IANA time zones are rejected by the server');
 const unauthenticated=await request.newContext({baseURL});check((await unauthenticated.put('/api/account/settings',{data:{}})).status()===403,'settings mutations require request-source protection');await unauthenticated.dispose();
 for (const [width, height] of [[1440, 1000], [390, 844]]) {
  await page.setViewportSize({width, height});
  await page.locator('#settings-space-name').waitFor();
  const general = await spaceSettingsGeometry(page, 'settings-space-name');
  const collaborators = page.getByRole('link',{name:'Collaborators',exact:true});
  await collaborators.click();
  await page.locator('#invite-email').waitFor();
  check(await page.getByRole('heading',{name:'Space settings',level:1,exact:true}).count()===1&&await collaborators.getAttribute('aria-current')==='page','space settings keeps its title and marks Collaborators current');
  assert.deepEqual(await spaceSettingsGeometry(page, 'invite-email'), general, 'Space settings tabs share a header, gutters and field geometry at '+width+'px');
  check(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'collaborators fit at '+width+'px');
  await page.screenshot({path:join(directory,'space-collaborators-'+width+'.png'),fullPage:true,animations:'disabled'});
  if (width===1440) await page.getByRole('link',{name:'General',exact:true}).click();
 }
 await page.setViewportSize({width:1440,height:1000});
 const memberPage = await pageFor();
 await memberPage.goto(baseURL + '/login');
 await memberPage.getByLabel('Username or email', { exact: true }).fill('charlie');
 await memberPage.getByLabel('Password', { exact: true }).fill('Ourdocs123!');
 await memberPage.getByRole('button', { name: 'Sign in', exact: true }).click();
 await memberPage.waitForURL('**/spaces/product');
 await memberPage.goto(baseURL + '/spaces/product/settings');
 const leaveTrigger = memberPage.getByRole('button', { name: 'Leave space', exact: true });
 await leaveTrigger.click();
 const leaveDialog = memberPage.getByRole('dialog', { name: 'Leave space', exact: true });
 await leaveDialog.waitFor();
 const leaveCancel = leaveDialog.getByRole('button', { name: 'Cancel', exact: true });
 check(await leaveDialog.evaluate(dialog => dialog.matches(':modal')), 'leaving a space opens a native confirmation');
 check(await leaveCancel.evaluate(button => button === document.activeElement), 'Cancel receives initial focus when leaving a space');
 await leaveCancel.click();
 await leaveDialog.waitFor({ state: 'hidden' });
 check(await leaveTrigger.evaluate(button => button === document.activeElement), 'canceling restores focus to Leave space');
 check((await member.get('/api/documents/welcome')).status() === 200, 'canceling keeps space access');

 const removeTrigger = page.getByRole('button', { name: 'Remove collaborator', exact: true });
 const removeDialog = page.getByRole('dialog', { name: 'Remove collaborator', exact: true });
 await removeTrigger.click();
 await removeDialog.waitFor();
 check(await removeDialog.evaluate(dialog => dialog.matches(':modal')), 'removing a collaborator opens a native confirmation');
 check((await member.get('/api/documents/welcome')).status() === 200, 'opening the confirmation keeps collaborator access');
 await page.keyboard.press('Escape');
 await removeDialog.waitFor({ state: 'hidden' });
 check(await removeTrigger.evaluate(button => button === document.activeElement), 'Escape restores focus to Remove collaborator');
 await removeTrigger.click();
 await removeDialog.getByRole('button', { name: 'Remove collaborator', exact: true }).click();
 await removeDialog.waitFor({ state: 'hidden' });
 await removeTrigger.waitFor({ state: 'hidden' });
 check((await member.get('/api/documents/welcome')).status() === 404, 'the removed collaborator loses document access');
 await member.dispose();
 await page.locator('#account-menu-trigger').click();await page.getByRole('menuitem',{name:'Personal settings',exact:true}).click();await page.getByRole('button',{name:'Remove',exact:true}).click();await page.waitForFunction(()=>!document.querySelector('.user-avatar img'));check(true,'avatar removal restores the identity initial');
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Personal and space settings passed ('+checks+' assertions). Evidence: '+directory);
}catch(error){console.error(log);console.error(errors);for(const [index,context]of contexts.entries())for(const page of context.pages()){console.error(await page.locator('body').innerText());await page.screenshot({path:join(directory,'failure-'+index+'.png'),fullPage:true,animations:'disabled'});}throw error;}finally{await writeFile(join(directory,'server.log'),log);for(const context of contexts)await context.close();await closeBrowser(browser);if(server)await stopChildServer(server);}
