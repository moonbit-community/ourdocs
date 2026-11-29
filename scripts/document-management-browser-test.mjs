import assert from 'node:assert/strict';
import {spawn,spawnSync} from 'node:child_process';
import {mkdir,mkdtemp,copyFile,writeFile} from 'node:fs/promises';
import {resolve,join} from 'node:path';
import {existsSync,readFileSync} from 'node:fs';
import {chromium,request} from 'playwright';
import {syntaxAssets} from './syntax-assets.mjs';
import {shellAssets} from './shell-assets.mjs';
import {closeBrowser,stopChildServer} from './browser-test-cleanup.mjs';
const root=resolve(import.meta.dirname,'..'),directory=await mkdtemp(join(root,'.preview/document-management-')),assets=join(directory,'public'),mail=join(directory,'mail');await mkdir(assets);await syntaxAssets(assets);
for(const file of ['index.html','styles.css','favicon.svg','offline-worker.js'])await copyFile(join(root,'frontend/public',file),join(assets,file));
await copyFile(join(root,'editor/theme.css'),join(assets,'editor.css'));await copyFile(join(root,'_build/js/release/build/ourdocs/frontend/main/main.js'),join(assets,'app.js'));await shellAssets(assets);
const port=Number(process.env.OURDOCS_DOCUMENT_MANAGEMENT_PORT||4555),baseURL='http://127.0.0.1:'+port,env={...process.env,OURDOCS_DB:join(directory,'data.sqlite'),OURDOCS_ASSETS:assets,OURDOCS_PORT:String(port),OURDOCS_MAIL_TRANSPORT:'file',OURDOCS_MAIL_DIR:mail,OURDOCS_ORIGIN:baseURL};
const dependencies=join(root,'.preview/editor-ci-deps');if(process.platform==='linux'&&existsSync(join(dependencies,'root'))){const arch=process.arch==='arm64'?'aarch64-linux-gnu':'x86_64-linux-gnu';env.LD_LIBRARY_PATH=[join(dependencies,'root/usr/lib',arch),join(dependencies,'root/lib',arch),env.LD_LIBRARY_PATH].filter(Boolean).join(':');env.FONTCONFIG_FILE=join(dependencies,'fonts.conf');}
for(const [key,tool]of [['OURDOCS_FFMPEG','ffmpeg'],['OURDOCS_FFPROBE','ffprobe']]){if(env[key])continue;const bundled=join(dependencies,'root/usr/bin',tool);if(process.platform==='linux'&&existsSync(bundled)){env[key]=bundled;env.OURDOCS_IMAGE_LIBRARY_PATH=readFileSync(join(dependencies,'library-path'),'utf8').trim();}else{const found=spawnSync('which',[tool],{encoding:'utf8'});assert.equal(found.status,0,tool+' is required');env[key]=found.stdout.trim();}}
assert.equal(spawnSync(join(root,'_build/native/release/build/ourdocs/backend/seed/seed.exe'),[],{env,encoding:'utf8'}).status,0);
const browser=await (process.env.OURDOCS_DOCUMENT_MANAGEMENT_BROWSER==='webkit'?(await import('playwright')).webkit:chromium).launch({headless:true,env}),contexts=[],errors=[];let server,log='',checks=0;const check=(value,message)=>{assert.ok(value,message);checks++;};
async function pageFor(){const context=await browser.newContext({serviceWorkers:'block',viewport:{width:1440,height:1000},reducedMotion:'reduce'});contexts.push(context);const page=await context.newPage();page.on('pageerror',error=>errors.push(error.message));return page;}
try{
 server=spawn(join(root,'_build/native/release/build/ourdocs/backend/server/server.exe'),[],{env,stdio:['ignore','pipe','pipe']});for(const stream of [server.stdout,server.stderr])stream.on('data',data=>log+=data);
 for(let i=0;i<100;i++){if(server.exitCode!==null)throw Error(log);try{if((await fetch(baseURL+'/api/health')).ok)break;}catch{}await new Promise(done=>setTimeout(done,100));}



 const page=await pageFor();await page.goto(baseURL+'/login');await page.getByLabel('Username or email',{exact:true}).fill('alice');await page.getByLabel('Password',{exact:true}).fill('Ourdocs123!');await page.getByRole('button',{name:'Sign in',exact:true}).click();await page.getByRole('heading',{name:'Product & Design',exact:true}).waitFor();
 const headers={'X-Ourdocs-Request':'1'},api=page.context().request;
 const pollingPage = await pageFor();
 const pollingLogin = await pollingPage.context().request.post(baseURL + '/api/login', {
  headers, data: { username: 'alice', password: 'Ourdocs123!' },
 });
 assert.equal(pollingLogin.status(), 200);
 await pollingPage.clock.install();
 await pollingPage.goto(baseURL + '/spaces/product');
 await pollingPage.getByRole('heading', { name: 'Product & Design', exact: true }).waitFor();
 await pollingPage.evaluate(() => {
  let hidden = true;
  Object.defineProperty(document, 'hidden', { configurable: true, get: () => hidden });
  window.showPollingPage = () => {
   hidden = false;
   document.dispatchEvent(new Event('visibilitychange'));
   window.dispatchEvent(new Event('focus'));
   window.dispatchEvent(new Event('online'));
  };
  window.hidePollingPage = () => {
   hidden = true;
   document.dispatchEvent(new Event('visibilitychange'));
  };
  window.hidePollingPage();
 });
 const polled = [], endpoints = ['/api/me', '/api/spaces/product/documents'];
 pollingPage.on('request', request => {
  const path = new URL(request.url()).pathname;
  if (request.method() === 'GET' && endpoints.includes(path)) polled.push(path);
 });
 await pollingPage.clock.fastForward(65000);
 check(polled.length === 0, 'hidden tabs pause session and document-list requests');
 const refreshed = endpoints.map(path => pollingPage.waitForResponse(response => new URL(response.url()).pathname === path));
 await pollingPage.evaluate(() => window.showPollingPage());
 await pollingPage.clock.runFor(200);
 await Promise.all(refreshed);
 check(polled.length === 2, 'visibility, focus and reconnect coalesce to one refresh per resource');
 await pollingPage.clock.fastForward(11000);
 check(polled.length === 2, 'the former five- and ten-second timers do not keep polling a visible tab');
 await pollingPage.evaluate(() => window.hidePollingPage());
 const accountPeer = await pollingPage.context().newPage();
 await accountPeer.goto(baseURL + '/spaces/product');
 await accountPeer.getByRole('heading', { name: 'Product & Design', exact: true }).waitFor();
 check(polled.length === 2, 'updating the same cached account in a peer does not trigger verification');
 const signedOut = pollingPage.waitForResponse(response => new URL(response.url()).pathname === '/api/me' && response.status() === 401);
 await accountPeer.locator('#account-menu-trigger').click();
 await accountPeer.getByRole('menuitem', { name: 'Sign out', exact: true }).click();
 await signedOut;
 await pollingPage.getByRole('button', { name: 'Sign in', exact: true }).waitFor();
 check(polled.length === 3, 'signing out in a peer revalidates only identity in a hidden tab');
 await pollingPage.context().close();
 const ids=()=>page.locator('.document-table tbody > tr').evaluateAll(rows=>rows.map(row=>row.dataset.sortId));
 const sidebarIds=()=>page.locator('.sidebar-document-row').evaluateAll(rows=>rows.map(row=>row.dataset.sortId));
 await page.locator('.workspace-heading').click();await page.mouse.move(1000,50);await page.waitForTimeout(150);
 const firstListRow=page.locator('.document-table tbody tr').first(),firstListGeometry=await firstListRow.boundingBox();
 check(await firstListRow.locator('.document-grip,.document-more').evaluateAll(nodes=>nodes.every(node=>getComputedStyle(node).opacity==='0'&&getComputedStyle(node).pointerEvents==='none')),'list grip and actions are hidden before row hover');
 await firstListRow.hover();await page.waitForTimeout(150);
 check(await firstListRow.locator('.document-grip,.document-more').evaluateAll(nodes=>nodes.every(node=>getComputedStyle(node).opacity==='1')),'row hover reveals both list actions');
 check(Math.abs((await firstListRow.boundingBox()).width-firstListGeometry.width)<1,'revealing actions preserves row geometry');
 const firstSidebarRow=page.locator('.sidebar-document-row').first(),sidebarLink=firstSidebarRow.locator('.document-link');
 const sidebarTitle=sidebarLink.locator('span:not(.icon)'),sidebarMore=firstSidebarRow.locator('.document-more');
 const titleWidth=(await sidebarTitle.boundingBox()).width;
 check(await firstSidebarRow.locator('.document-grip').count()===0,'sidebar documents have no separate drag handle');
 check(await sidebarLink.evaluate(link=>{
  const name=link.querySelector('span:not(.icon)'),icon=link.querySelector('.icon'),home=link.closest('nav').querySelector('.nav-link:not(.document-link)');
  const homeName=home.querySelector('span:not(.icon)'),homeIcon=home.querySelector('.icon');
  return Math.abs(name.getBoundingClientRect().left-homeName.getBoundingClientRect().left)<1&&Math.abs(icon.getBoundingClientRect().left-homeIcon.getBoundingClientRect().left)<1;
 }),'sidebar document icons and names share the workspace navigation columns');
 check(await sidebarLink.evaluate(link=>{
  const title=link.querySelector('span:not(.icon)'),nav=link.closest('nav'),home=nav.querySelector('.nav-link');
  const [rowBox,navBox]=[link,nav].map(el=>el.getBoundingClientRect());
  return Math.abs(title.getBoundingClientRect().left-home.querySelector('span:not(.icon)').getBoundingClientRect().left)<1
   &&Math.abs(rowBox.left-navBox.left-(navBox.right-rowBox.right))<1
   &&Math.abs(rowBox.right-title.getBoundingClientRect().right-parseFloat(getComputedStyle(link).paddingInlineStart))<1;
 }),'sidebar titles align with workspace navigation and use symmetric space without a button slot');
 check(await sidebarMore.evaluate(el=>getComputedStyle(el).opacity==='0'&&getComputedStyle(el).pointerEvents==='none'),'the hidden menu cannot intercept a click');
 await firstSidebarRow.hover();
 check(Math.abs((await sidebarTitle.boundingBox()).width-titleWidth)<1,'revealing sidebar actions preserves title width');
 check(await sidebarTitle.evaluate(el=>{
  const style=getComputedStyle(el),button=el.closest('.sidebar-document-row').querySelector('.document-more').getBoundingClientRect();
  return style.textOverflow==='ellipsis'&&Math.abs(el.getBoundingClientRect().right-parseFloat(style.paddingInlineEnd)-button.left)<1;
 }),'the title keeps a visible ellipsis immediately before the floating action');
 check(await sidebarMore.evaluate(el=>{const opacity=Number(getComputedStyle(el).opacity);return opacity>0&&opacity<1;}),'row hover reveals a translucent menu button');
 async function editTailInPlace(expected,label){
  const id=expected.at(-1),original=await(await api.get(baseURL+'/api/documents/'+id)).json();
  await page.goto(baseURL+'/documents/'+id);await page.locator('.document-title-button').waitFor();
  await page.locator('.document-title-button').click();await page.locator('.document-title-input').fill(original.document.title+' '+label);
  await page.locator('.document-title-input').blur();await page.locator('.document-title-button').filter({hasText:label}).waitFor();await page.locator('[data-save-status="saved"]').waitFor({ state: 'attached' });
  check(JSON.stringify(await sidebarIds())===JSON.stringify(expected),label+': local title edits keep the sidebar order');
  await page.locator('.blocks-surface p').first().click();await page.keyboard.press('End');await page.keyboard.insertText(' Stable ordering '+label+'.');
  let persisted;
  for(let attempt=0;attempt<100;attempt++){persisted=await(await api.get(baseURL+'/api/documents/'+id)).json();if(persisted.content.revision>original.content.revision)break;await new Promise(done=>setTimeout(done,100));}
  check(persisted.content.revision>original.content.revision,label+': the body edit reaches the server');
  check(JSON.stringify(await sidebarIds())===JSON.stringify(expected),label+': local body edits keep the sidebar order');
  check(JSON.stringify((await(await api.get(baseURL+'/api/spaces/product/documents')).json()).documents.map(doc=>doc.id))===JSON.stringify(expected),label+': server reads preserve order after title and body edits');
  const renamed=persisted.document;assert.equal((await api.put(baseURL+'/api/documents/'+id+'/title',{headers,data:{title:original.document.title,title_revision:renamed.title_revision}})).status(),200);
  await page.goto(baseURL+'/spaces/product');await page.locator('.document-table').waitFor();check(JSON.stringify(await ids())===JSON.stringify(expected),label+': full navigation preserves document order');
 }
 const initial=await ids();await editTailInPlace(initial,'before manual sorting');
 const before=await(await api.get(baseURL+'/api/documents/welcome')).json();
 const from=await page.locator('.document-table tbody tr').last().locator('.document-grip').boundingBox(),to=await page.locator('.document-table tbody tr').first().boundingBox();
 await page.locator('.document-table tbody tr').last().hover();await page.mouse.move(from.x+from.width/2,from.y+from.height/2);await page.mouse.down();await page.mouse.move(to.x+12,to.y+4,{steps:12});check(await page.locator('.document-table tbody[data-drop]').count()===1,'document drag displays the insertion line');
 const saved=page.waitForResponse(r=>r.url().endsWith('/documents/order')&&r.request().method()==='PUT');await page.mouse.up();assert.equal((await saved).status(),200);await page.waitForFunction(id=>document.querySelector('.document-table tbody tr')?.dataset.sortId===id,initial.at(-1));
 const toast=text=>page.getByRole('region',{name:'Notifications',exact:true}).getByText(text,{exact:true});
 await toast('Document order saved for this space.').waitFor();
 const order=await ids();check(order[0]===initial.at(-1),'drop commits the destination shown by the insertion line');check(JSON.stringify(await sidebarIds())===JSON.stringify(order),'sidebar and workspace share one document order');
 await page.reload();await page.getByRole('heading',{name:'Product & Design',exact:true}).waitFor();check(JSON.stringify(await ids())===JSON.stringify(order),'manual document order survives reload');
 await editTailInPlace(order,'after manual sorting');

 const newDocResponse=await api.post(baseURL+'/api/spaces/product/documents',{headers,data:{request_id:'c'.repeat(32),title:'New ordered note'}});assert.equal(newDocResponse.status(),201);const newDoc=await newDocResponse.json();const withNew=(await(await api.get(baseURL+'/api/spaces/product/documents')).json()).documents.map(doc=>doc.id);check(withNew[0]===newDoc.id&&JSON.stringify(withNew.slice(1))===JSON.stringify(order),'new documents prepend without disturbing the saved order');await api.delete(baseURL+'/api/documents/'+newDoc.id,{headers});
 const charlie=await request.newContext({baseURL,extraHTTPHeaders:headers});await charlie.post('/api/login',{data:{username:'charlie',password:'Ourdocs123!'}});check(JSON.stringify((await(await charlie.get('/api/spaces/product/documents')).json()).documents.map(d=>d.id))===JSON.stringify(order),'collaborators see the same manual order');
 const sidebarSource=page.locator('.sidebar-document-row').nth(1).locator('.document-link');
 const sourceBox=await sidebarSource.boundingBox(),targetBox=await firstSidebarRow.boundingBox();
 async function dragSidebarRow(){
  await page.mouse.move(sourceBox.x+32,sourceBox.y+sourceBox.height/2);
  await page.mouse.down();
  await page.mouse.move(sourceBox.x+32,targetBox.y+4,{steps:10});
  check(await page.locator('.sidebar-documents[data-drop]').count()===1,'dragging the document link shows a sidebar insertion line');
 }
 await dragSidebarRow();await page.keyboard.press('Escape');await page.mouse.up();
 const canceledOrder=await sidebarIds(),canceledUrl=page.url();
 check(canceledUrl.endsWith('/spaces/product')&&JSON.stringify(canceledOrder)===JSON.stringify(order),'canceling a row drag neither reorders nor opens the document: '+JSON.stringify({canceledUrl,canceledOrder,order}));
 const canceledTarget=await firstSidebarRow.getAttribute('data-sort-id'),canceledTitle=await firstSidebarRow.locator('.document-link').innerText();
 await firstSidebarRow.locator('.document-link').click();await page.getByRole('heading',{name:canceledTitle,exact:true}).waitFor();
 check(page.url().endsWith('/documents/'+canceledTarget),'a normal title click still opens the canceled drag target');
 await page.goto(baseURL+'/spaces/product');await firstSidebarRow.waitFor();
 await dragSidebarRow();
 const sorted=()=>page.waitForResponse(r=>r.url().endsWith('/documents/order')&&r.request().method()==='PUT');
 const sidebarSaved=sorted();await page.mouse.up();assert.equal((await sidebarSaved).status(),200);
 await page.waitForFunction(id=>document.querySelector('.sidebar-document-row')?.dataset.sortId===id&&document.querySelector('.sidebar-documents')?.getAttribute('aria-busy')==='false',order[1]);
 check(page.url().endsWith('/spaces/product')&&(await ids())[0]===order[1],'dropping a document row saves its position without following its link');
 const focusedLink=firstSidebarRow.locator('.document-link');
 check(await focusedLink.evaluate(el=>el===document.activeElement),'dropping keeps focus on the moved document link');
 const keyboardSaved=sorted();await focusedLink.press('Alt+Shift+ArrowDown');assert.equal((await keyboardSaved).status(),200);
 await page.waitForFunction(id=>document.querySelector('.sidebar-document-row')?.dataset.sortId===id&&document.querySelector('.sidebar-documents')?.getAttribute('aria-busy')==='false',order[0]);
 check(JSON.stringify(await ids())===JSON.stringify(order),'focused document links support keyboard reordering');
 await sidebarMore.press('ArrowDown');
 const moveUp=page.getByRole('button',{name:'Move up',exact:true}),moveDown=page.getByRole('button',{name:'Move down',exact:true});
 await moveDown.waitFor();
 check(await moveUp.isDisabled(),'the first document cannot move higher');
 const menuSaved=sorted();await moveDown.click();assert.equal((await menuSaved).status(),200);
 await page.waitForFunction(id=>document.querySelectorAll('.sidebar-document-row')[1]?.dataset.sortId===id&&document.querySelector('.sidebar-documents')?.getAttribute('aria-busy')==='false',order[0]);
 check((await ids())[1]===order[0],'the sidebar menu moves a document without a drag gesture');
 const keyboardOrder=await ids();await page.route('**/documents/order',route=>route.fulfill({status:500,contentType:'application/json',body:'{"error":"server"}'}));await page.locator('.document-table tbody tr').first().locator('.document-grip').focus();await page.keyboard.press('ArrowDown');await page.getByRole('alert').waitFor();await page.waitForFunction(expected=>JSON.stringify([...document.querySelectorAll('.document-table tbody tr')].map(r=>r.dataset.sortId))===expected,JSON.stringify(keyboardOrder));check(true,'failed document-order save restores the previous order');await page.unroute('**/documents/order');

 const peer=await pageFor();await peer.goto(baseURL+'/login');await peer.getByLabel('Username or email',{exact:true}).fill('charlie');await peer.getByLabel('Password',{exact:true}).fill('Ourdocs123!');await peer.getByRole('button',{name:'Sign in',exact:true}).click();await peer.getByRole('heading',{name:'Product & Design',exact:true}).waitFor();await peer.goto(baseURL+'/documents/welcome');await peer.getByRole('heading',{name:'Welcome to our shared space',exact:true}).waitFor();await peer.locator('[data-save-status=saved]').waitFor({ state: 'attached' });
 const welcomeRow = page.locator('.document-table [data-sort-id="welcome"]');
 const trashOpener = welcomeRow.getByRole('button',{name:'Actions for Welcome to our shared space',exact:true});
 const trashDialog = page.getByRole('dialog', { name: 'Move “Welcome to our shared space” to trash?', exact: true });
 const confirmTrash = trashDialog.getByRole('button', { name: 'Move to trash', exact: true });
 const cancelTrash = trashDialog.getByRole('button', { name: 'Cancel', exact: true });
 async function openTrashConfirmation() {
  await welcomeRow.hover();
  await trashOpener.click();
  await page.getByRole('button', { name: 'Move to trash', exact: true }).click();
  await trashDialog.waitFor();
 }

 await openTrashConfirmation();
 check(await trashDialog.evaluate(dialog => dialog.matches(':modal')), 'trash confirmation uses the native modal top layer');
 check(await cancelTrash.evaluate(button => button === document.activeElement), 'Cancel receives initial focus');
 check((await api.get(baseURL+'/api/documents/welcome')).status()===200,'opening the modal keeps the document active');
 await page.screenshot({ path: join(directory, 'trash-confirmation.png'), animations: 'disabled' });
 await page.mouse.click(4, 4);
 check(await trashDialog.isVisible(), 'a click on the backdrop keeps the destructive confirmation open');
 await page.keyboard.press('Escape');
 await trashDialog.waitFor({ state: 'hidden' });
 check(await trashOpener.evaluate(button => button === document.activeElement), 'Escape restores focus to the action menu trigger');
 await openTrashConfirmation();
 await cancelTrash.click();
 await trashDialog.waitFor({ state: 'hidden' });
 check((await api.get(baseURL+'/api/documents/welcome')).status()===200,'Cancel keeps the document active');

 const trashRoute = '**/api/documents/welcome';
 let finishFirstAttempt;
 const firstAttempt = new Promise(resolve => { finishFirstAttempt = resolve; });
 await page.route(trashRoute, async route => {
  if (route.request().method() !== 'DELETE') return route.continue();
  await firstAttempt;
  await route.fulfill({ status: 500, contentType: 'application/json', body: JSON.stringify({ error: 'server' }) });
 });
 await openTrashConfirmation();
 try {
  await Promise.all([
   page.waitForRequest(request => request.url() === baseURL + '/api/documents/welcome' && request.method() === 'DELETE'),
   confirmTrash.click(),
  ]);
  await trashDialog.and(page.locator('[aria-busy="true"]')).waitFor();
  check(await cancelTrash.isDisabled() && await confirmTrash.isDisabled(), 'a pending confirmation disables both buttons');
  await page.keyboard.press('Escape');
  check(await trashDialog.isVisible(), 'Escape keeps the pending confirmation open');
 } finally {
  finishFirstAttempt();
 }
 await trashDialog.getByRole('alert').waitFor();
 check(await confirmTrash.isEnabled(), 'a mutation error appears inside the modal and allows retry');
 await page.unroute(trashRoute);
 await confirmTrash.click();
 await trashDialog.waitFor({ state: 'hidden' });
 await toast('Document moved to trash.').waitFor();
 check((await api.get(baseURL+'/api/documents/welcome')).status()===404,'trashed document is unavailable through the original URL');
 check((await charlie.put('/api/documents/welcome/state',{data:before.content})).status()===404,'trashed document rejects collaborator writes');
 check(await page.locator('.sidebar-document-row[data-sort-id="welcome"]').count()===0,'deleted document leaves sidebar immediately');
 await peer.waitForURL(baseURL+'/spaces/product',{timeout:25000});
 check(true,'collaborator viewing the deleted document returns to its space');
 const restoreWelcome=page.locator('.trash-document-row').filter({hasText:'Welcome to our shared space'}).getByRole('button',{name:'Restore',exact:true});
 async function openTrash(){
  check(await page.getByRole('link',{name:'Trash',exact:true}).count()===0,'Trash is tucked into the space menu');
  const panel=page.locator('#space-switcher-panel');
  await page.getByRole('button',{name:'Switch space',exact:true}).click();
  await panel.getByRole('link',{name:'Trash',exact:true}).click();
  await page.waitForURL(baseURL+'/spaces/product/trash');
  await page.getByRole('heading',{name:'Trash',exact:true}).waitFor();
  await panel.waitFor({state:'hidden'});
 }
 await page.reload();await page.locator('.document-table').waitFor();
 await openTrash();await restoreWelcome.waitFor();check(true,'desktop space menu opens the current space Trash');
 await page.reload();await restoreWelcome.waitFor();check(true,'trash supports direct entry and reload');
 await restoreWelcome.click();await page.waitForFunction(()=>![...document.querySelectorAll('.trash-document-row')].some(row=>row.textContent.includes('Welcome to our shared space')));
 const restored=await(await api.get(baseURL+'/api/documents/welcome')).json();check(restored.content.state===before.content.state&&restored.content.revision===before.content.revision,'restore retains the exact document state and revision');
 await toast('Document restored.').waitFor();
 await page.getByRole('link',{name:'All documents',exact:true}).click();await page.getByRole('heading',{name:'Product & Design',exact:true}).waitFor();check(JSON.stringify(await ids())===JSON.stringify(keyboardOrder),'restored document returns to the manual position');
 const welcomeSidebar = page.locator('.sidebar-document-row[data-sort-id="welcome"]');
 await welcomeSidebar.locator('.document-link').click();
 await page.getByRole('heading', { name: 'Welcome to our shared space', exact: true }).waitFor();
 await welcomeSidebar.hover();
 await welcomeSidebar.locator('.document-more').click();
 await page.getByRole('button', { name: 'Move to trash', exact: true }).click();
 await confirmTrash.click();
 await page.waitForURL(baseURL + '/spaces/product');
 check(true, 'trashing an open document from the sidebar returns to its space');
 const denied=await request.newContext({baseURL,extraHTTPHeaders:headers});await denied.post('/api/login',{data:{username:'bob',password:'Ourdocs123!'}});check((await denied.delete('/api/documents/welcome')).status()===404,'outside account cannot trash a document');check((await denied.post('/api/documents/welcome/restore')).status()===404,'outside account cannot restore a document');check((await denied.get('/api/spaces/product/trash')).status()===404,'trash listing is space-authorized');await denied.dispose();
 const simple=await request.newContext({baseURL});check((await simple.delete('/api/documents/welcome')).status()===403,'delete requires a non-simple source header');check((await simple.put('/api/spaces/product/documents/order',{headers,data:{documents:keyboardOrder}})).status()===401,'anonymous document ordering is rejected');await simple.dispose();
 await page.reload();await page.getByRole('heading',{name:'Product & Design',exact:true}).waitFor();
 await page.screenshot({path:join(directory,'documents-desktop.png'),fullPage:true,animations:'disabled'});
 await page.setViewportSize({width:320,height:844});
 await openTrash();await restoreWelcome.click();await toast('Document restored.').waitFor();
 await page.locator('.breadcrumbs').getByRole('link',{name:'Product & Design',exact:true}).click();await page.locator('.document-table').waitFor();
 check((await ids()).includes('welcome'),'mobile users can open Trash, restore a document, and return to their space');
 const toggle=page.getByRole('button',{name:'Reorder documents',exact:true}),firstGrip=firstListRow.locator('.document-grip');
 check(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'document controls fit mobile width');
 check(await firstGrip.isHidden()&&await toggle.getAttribute('aria-pressed')==='false','compact list reserves no grip width before sorting');
 const nameHeader=page.getByRole('columnheader',{name:'Name',exact:true});
 check(await nameHeader.count()===1&&await nameHeader.evaluate(el=>el.getBoundingClientRect().height<2),'compact list retains its semantic header without a visible row');
 await toggle.click();await firstGrip.waitFor();check(await toggle.getAttribute('aria-pressed')==='true','sorting mode exposes the handles');
 const beforeSort=await ids(),compactSaved=page.waitForResponse(r=>r.url().endsWith('/documents/order')&&r.request().method()==='PUT');
 await firstGrip.press('ArrowDown');assert.equal((await compactSaved).status(),200);
 await page.waitForFunction(id=>document.querySelectorAll('.document-table tbody tr')[1]?.dataset.sortId===id,beforeSort[0]);
 await toggle.click();await firstGrip.waitFor({state:'hidden'});check(await toggle.getAttribute('aria-pressed')==='false','leaving sorting mode gives its space back to the title');
 await firstListRow.hover();await firstListRow.locator('.document-more').click();await page.getByRole('button',{name:'Move to trash',exact:true}).waitFor();await page.screenshot({path:join(directory,'documents-mobile.png'),fullPage:true,animations:'disabled'});
 await page.getByRole('button', { name: 'Move to trash', exact: true }).click();
 const mobileDialog = page.getByRole('dialog', { name: /^Move .+ to trash\?$/ });
 await mobileDialog.waitFor();
 check(await mobileDialog.evaluate(dialog => {
  const box = dialog.getBoundingClientRect();
  return box.left >= 12 && box.right <= innerWidth - 12 && box.top >= 0 && box.bottom <= innerHeight;
 }), 'the confirmation fits inside the 320px viewport');
 await page.screenshot({ path: join(directory, 'trash-confirmation-mobile.png'), animations: 'disabled' });
 await mobileDialog.getByRole('button', { name: 'Cancel', exact: true }).click();
 await mobileDialog.waitFor({ state: 'hidden' });
 await charlie.dispose();check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Document management passed ('+checks+' assertions). Evidence: '+directory);
}catch(error){console.error(log);console.error(errors);for(const [index,context]of contexts.entries())for(const page of context.pages()){console.error(await page.locator('body').innerText());await page.screenshot({path:join(directory,'failure-'+index+'.png'),fullPage:true,animations:'disabled'});}throw error;}finally{await writeFile(join(directory,'server.log'),log);for(const context of contexts)await context.close();await closeBrowser(browser);if(server)await stopChildServer(server);}
