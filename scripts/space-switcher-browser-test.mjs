import { writeEditorCss } from './editor-css.mjs';
import { changeAccountLanguage } from './browser-account-preferences.mjs';
import assert from 'node:assert/strict';
import {spawn,spawnSync} from 'node:child_process';
import {mkdir,mkdtemp,copyFile,writeFile} from 'node:fs/promises';
import {resolve,join} from 'node:path';
import {existsSync} from 'node:fs';
import {chromium,request} from 'playwright';
import {syntaxAssets} from './syntax-assets.mjs';
import {shellAssets} from './shell-assets.mjs';
import {closeBrowser,stopChildServer} from './browser-test-cleanup.mjs';
const root=resolve(import.meta.dirname,'..'),directory=await mkdtemp(join(root,'.preview/space-switcher-')),assets=join(directory,'public'),mail=join(directory,'mail');await mkdir(assets);await syntaxAssets(assets);
for(const file of ['index.html','styles.css','favicon.svg','offline-worker.js'])await copyFile(join(root,'frontend/public',file),join(assets,file));
await writeEditorCss(root, assets);await copyFile(join(root,'_build/js/release/build/ourdocs/frontend/main/main.js'),join(assets,'app.js'));await shellAssets(assets);
const port=Number(process.env.OURDOCS_SWITCHER_PORT||4550),baseURL='http://127.0.0.1:'+port,env={...process.env,OURDOCS_DB:join(directory,'data.sqlite'),OURDOCS_ASSETS:assets,OURDOCS_PORT:String(port),OURDOCS_MAIL_TRANSPORT:'file',OURDOCS_MAIL_DIR:mail,OURDOCS_ORIGIN:baseURL};
const dependencies=join(root,'.preview/editor-ci-deps');if(process.platform==='linux'&&existsSync(join(dependencies,'root'))){const arch=process.arch==='arm64'?'aarch64-linux-gnu':'x86_64-linux-gnu';env.LD_LIBRARY_PATH=[join(dependencies,'root/usr/lib',arch),join(dependencies,'root/lib',arch),env.LD_LIBRARY_PATH].filter(Boolean).join(':');env.FONTCONFIG_FILE=join(dependencies,'fonts.conf');}
assert.equal(spawnSync(join(root,'_build/native/release/build/ourdocs/backend/seed/seed.exe'),[],{env,encoding:'utf8'}).status,0);
const browser=await (process.env.OURDOCS_SWITCHER_BROWSER==='webkit'?(await import('playwright')).webkit:chromium).launch({headless:true,env}),contexts=[],errors=[];let server,log='',checks=0;const check=(value,message)=>{assert.ok(value,message);checks++;};
async function pageFor(){const context=await browser.newContext({serviceWorkers:'block',viewport:{width:1440,height:1000},reducedMotion:'reduce'});contexts.push(context);const page=await context.newPage();page.on('pageerror',error=>errors.push(error.message));return page;}
async function aboveRight(panel,trigger){
 const t=await trigger.boundingBox(),p=await panel.boundingBox();
 check(Math.abs(p.x+p.width-t.x-t.width)<1&&Math.abs(t.y-p.y-p.height-6)<1,'space menu opens above with matching right edges: '+JSON.stringify({trigger:t,panel:p}));
}
try{
 server=spawn(join(root,'_build/native/release/build/ourdocs/backend/server/server.exe'),[],{env,stdio:['ignore','pipe','pipe']});for(const stream of [server.stdout,server.stderr])stream.on('data',data=>log+=data);
 for(let i=0;i<100;i++){if(server.exitCode!==null)throw Error(log);try{if((await fetch(baseURL+'/api/health')).ok)break;}catch{}await new Promise(done=>setTimeout(done,100));}

 const page=await pageFor();await page.goto(baseURL+'/login');await page.getByLabel('Username or email',{exact:true}).fill('alice');await page.getByLabel('Password',{exact:true}).fill('Ourdocs123!');await page.getByRole('button',{name:'Sign in',exact:true}).click();await page.getByRole('heading',{name:'Product & Design',exact:true}).waitFor();
 const api=page.context().request,headers={'X-Ourdocs-Request':'1'};
 for(const [i,name]of ['Research notes','Design partners','Product archive'].entries()){const r=await api.post(baseURL+'/api/spaces',{headers,data:{request_id:String(i+1).repeat(32),name,description:''}});assert.equal(r.status(),201);}
 await page.reload();await page.waitForFunction(()=>document.querySelectorAll('.space-option').length===5);
 const trigger=()=>page.getByRole('button',{name:'Switch space',exact:true}),panel=()=>page.locator('#space-switcher-panel');
 const ids=()=>page.locator('.space-option-row').evaluateAll(rows=>rows.map(row=>row.dataset.spaceId));
 const initial=await ids();
 const unsigned=await request.newContext({baseURL});check((await unsigned.put('/api/spaces/order',{data:{spaces:initial}})).status()===403,'reordering requires the mutation source header');check((await unsigned.put('/api/spaces/order',{headers,data:{spaces:initial}})).status()===401,'anonymous users cannot save space order');await unsigned.dispose();
 const denied=await api.put(baseURL+'/api/spaces/order',{headers,data:{spaces:['engineering']}});check(denied.status()===400,'reordering cannot introduce inaccessible spaces');

 check(await page.locator('select#space-switcher').count()===0,'space identity is one rich switcher instead of a second form select');
 await trigger().click();await panel().waitFor({state:'visible'});check(await page.locator('.space-option[aria-current="true"]').count()===1,'the current space has one visible check');
 await page.mouse.move(900,60);check(await page.locator('.space-reorder-grip').evaluateAll(grips=>grips.every(grip=>getComputedStyle(grip).opacity==='0'&&getComputedStyle(grip).pointerEvents==='none')),'space reorder grips stay hidden until their row is active');
 const firstRow=page.locator('.space-option-row').first(),rowWidth=(await firstRow.boundingBox()).width;await firstRow.locator('.space-option').hover();
 check(await firstRow.locator('.space-reorder-grip').evaluate(grip=>getComputedStyle(grip).opacity==='1'&&getComputedStyle(grip).pointerEvents==='auto'),'hovering a space item reveals its reorder grip');
 check(await page.locator('.space-reorder-grip').nth(1).evaluate(grip=>getComputedStyle(grip).opacity==='0')&&(await firstRow.boundingBox()).width===rowWidth,'other grips stay hidden and revealing one does not change the row width');
 await page.mouse.move(900,60);await firstRow.locator('.space-reorder-grip').focus();check(await firstRow.locator('.space-reorder-grip').evaluate(grip=>getComputedStyle(grip).opacity==='1'),'keyboard focus reveals the reorder grip without mouse hover');await trigger().focus();
 await aboveRight(panel(),trigger());
 await panel().screenshot({path:join(directory,'space-switcher-detail.png'),animations:'disabled'});await page.screenshot({path:join(directory,'space-switcher-desktop.png'),fullPage:true,animations:'disabled'});
 await page.keyboard.press('Escape');await panel().waitFor({state:'hidden'});check(await trigger().evaluate(el=>el===document.activeElement),'Escape restores focus to trigger');
 await trigger().focus();await page.keyboard.press('ArrowDown');await panel().waitFor({state:'visible'});await page.waitForFunction(()=>document.activeElement?.matches('.space-option'));check(await page.locator('.space-option').first().evaluate(el=>el===document.activeElement),'keyboard open enters first space');
 await page.keyboard.press('End');check(await panel().getByRole('link',{name:'Trash',exact:true}).evaluate(el=>el===document.activeElement),'End reaches the final action');
 await page.keyboard.press('Escape');await trigger().click();await page.mouse.click(900,400);await panel().waitFor({state:'hidden'});check(true,'click outside dismisses popover');
 await trigger().click();
 const grip=page.locator('.space-reorder-grip').first();await grip.focus();const saved=page.waitForResponse(r=>r.url().endsWith('/api/spaces/order')&&r.request().method()==='PUT');await page.keyboard.press('ArrowDown');assert.equal((await saved).status(),200);await page.waitForFunction(expected=>document.querySelector('#space-options')?.getAttribute('aria-busy')==='false'&&document.querySelectorAll('.space-option-row')[1]?.dataset.spaceId===expected,initial[0]);
 await page.getByRole('region',{name:'Notifications',exact:true}).getByText('Space order saved.',{exact:true}).waitFor();
 const keyboardOrder=await ids();check(keyboardOrder[1]===initial[0]&&keyboardOrder[0]===initial[1],'keyboard grip moves the row and preserves list order');
 check(await page.locator(`.space-option-row[data-space-id="${initial[0]}"] .space-reorder-grip`).evaluate(el=>el===document.activeElement),'keyboard reorder restores the same handle focus');
 await page.reload();await page.waitForFunction(()=>document.querySelectorAll('.space-option').length===5);check(JSON.stringify(await ids())===JSON.stringify(keyboardOrder),'space order survives reload from the server');
 await trigger().click();
 const rows=page.locator('.space-option-row'),from=await rows.last().locator('.space-reorder-grip').boundingBox(),to=await rows.first().boundingBox();
 await page.mouse.move(from.x+from.width/2,from.y+from.height/2);await page.mouse.down();await page.mouse.move(to.x+18,to.y+4,{steps:12});check(await page.locator('#space-options[data-drop]').count()===1,'drag shows a single drop position');
 await page.keyboard.press('Escape');await page.mouse.up();check(JSON.stringify(await ids())===JSON.stringify(keyboardOrder)&&await page.locator('#space-options[data-drop]').count()===0,'Escape cancels drag without changing the order');
 await page.mouse.move(from.x+from.width/2,from.y+from.height/2);await page.mouse.down();await page.mouse.move(to.x+18,to.y+4,{steps:12});
 const dropped=page.waitForResponse(r=>r.url().endsWith('/api/spaces/order')&&r.request().method()==='PUT');await page.mouse.up();const dropResponse=await dropped;assert.equal(dropResponse.status(),200);await page.waitForFunction(()=>document.querySelector('#space-options')?.getAttribute('aria-busy')==='false');
 await page.waitForFunction(expected=>document.querySelector('.space-option-row')?.dataset.spaceId===expected,keyboardOrder.at(-1));const dragOrder=await ids();check(dragOrder[0]===keyboardOrder.at(-1),'pointer drop moves the actual row to the indicated position');
 await page.route('**/api/spaces/order',route=>route.fulfill({status:500,contentType:'application/json',body:'{"error":"server"}'}));
 await page.locator('.space-reorder-grip').first().focus();await page.keyboard.press('ArrowDown');await panel().getByRole('alert').waitFor();check(JSON.stringify(await ids())===JSON.stringify(dragOrder),'save failure restores the previous order');await page.unroute('**/api/spaces/order');
 await page.keyboard.press('Escape');await page.reload();await page.waitForFunction(()=>document.querySelectorAll('.space-option').length===5);check(JSON.stringify(await ids())===JSON.stringify(dragOrder),'pointer order survives reload');
 const inside=async(target,width,height)=>{
  await target.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
  const box=await target.boundingBox();
  check(box&&box.x>=11.5&&box.x+box.width<=width-11.5&&box.y>=11.5&&box.y+box.height<=height-11.5,'space picker keeps its viewport inset: '+JSON.stringify(box));
 };
 await page.setViewportSize({width:390,height:844});await trigger().click();await inside(panel(),390,844);
 const mobileTrigger=await trigger().boundingBox(),mobilePanel=await panel().boundingBox();
 check(Math.abs(mobilePanel.y-mobileTrigger.y-mobileTrigger.height-6)<1,'space menu opens below the compact header when there is no room above');
 await page.setViewportSize({width:320,height:460});await inside(panel(),320,460);await page.screenshot({path:join(directory,'space-switcher-mobile.png'),fullPage:true,animations:'disabled'});
 await panel().getByRole('link',{name:'Create space',exact:true}).click();await page.getByRole('heading',{name:'Create space',exact:true}).waitFor();check(await panel().isHidden(),'navigation closes the popup');

 const fallback=await pageFor();await fallback.context().addCookies(await page.context().cookies());
 await fallback.addInitScript(()=>{
   const supports=CSS.supports.bind(CSS);
   CSS.supports=(...args)=>args[0]==='(bottom:anchor(top)) and (position-try-fallbacks:flip-block)'?false:supports(...args);
 });
 await fallback.goto(baseURL+'/documents/welcome');
 const fallbackTrigger=fallback.getByRole('button',{name:'Switch space',exact:true});
 await fallbackTrigger.click();
 const fallbackPanel=fallback.locator('#space-switcher-panel[data-positioning=fallback]');
 await fallbackPanel.waitFor();await aboveRight(fallbackPanel,fallbackTrigger);
 await fallback.setViewportSize({width:320,height:460});await inside(fallbackPanel,320,460);
 await fallback.keyboard.press('Escape');check(await fallbackPanel.isHidden(),'fallback picker supports Escape');
 await fallback.context().close();

 await page.setViewportSize({width:1440,height:1000});
 for(let i=0;i<7;i++){const r=await api.post(baseURL+'/api/spaces',{headers,data:{request_id:(i+4).toString(16).repeat(32),name:'Planning notes '+(i+1),description:''}});assert.equal(r.status(),201);}
 await page.reload();await page.waitForFunction(()=>document.querySelectorAll('.space-option').length===12);await trigger().click();
 const scrollList=page.locator('#space-options'),scrollGrip=await page.locator('.space-reorder-grip').first().boundingBox(),scrollBox=await scrollList.boundingBox();
 await page.mouse.move(scrollGrip.x+scrollGrip.width/2,scrollGrip.y+scrollGrip.height/2);await page.mouse.down();await page.mouse.move(scrollBox.x+20,scrollBox.y+scrollBox.height+10,{steps:12});await page.waitForFunction(()=>document.querySelector('#space-options').scrollTop>40);check(true,'dragging near the edge scrolls long space lists');await page.keyboard.press('Escape');await page.mouse.up();
 await page.keyboard.press('Escape');
 const accountWorkspace = name => page.getByRole('heading', {name, exact:true});
 const research = await page.locator('.space-option-row')
   .filter({hasText:'Research notes'}).getAttribute('data-space-id');
 const researchPath = '/spaces/'+research;
 await trigger().click();
 await panel().getByRole('link',{name:/Research notes/}).click();
 await page.waitForURL(baseURL+researchPath);
 await accountWorkspace('Research notes').waitFor();

 await page.goto(baseURL+'/');
 await page.waitForURL(baseURL+researchPath);
 await accountWorkspace('Research notes').waitFor();
 await page.locator('.sidebar-heading .brand').click();
 await page.waitForURL(baseURL+researchPath);
 await accountWorkspace('Research notes').waitFor();
 check(true,'opening the root restores the last accessed space');

 const createdDoc = await api.post(baseURL+'/api/spaces/'+research+'/documents',{
   headers,data:{request_id:'d'.repeat(32),title:'Research document'},
 });
 assert.equal(createdDoc.status(),201);
 const researchDocument = '/documents/'+(await createdDoc.json()).id;
 await page.goto(baseURL+'/spaces/product');
 await accountWorkspace('Product & Design').waitFor();
 await page.goto(baseURL+researchDocument);
 await accountWorkspace('Research document').waitFor();
 await page.waitForFunction(()=>document.querySelector('.space-trigger-name')?.textContent==='Research notes');
 await page.goto(baseURL+'/');
 await page.waitForURL(baseURL+researchPath);
 await accountWorkspace('Research notes').waitFor();
 check(true,'a document deep link remembers its accessible workspace');

 assert.equal((await api.post(baseURL+'/api/logout',{headers})).status(),204);
 assert.equal((await api.post(baseURL+'/api/login',{headers,data:{username:'bob',password:'Ourdocs123!'}})).status(),200);
 await page.goto(baseURL+'/');
 await page.waitForURL(baseURL+'/spaces/engineering');
 await accountWorkspace('Engineering').waitFor();
 check(true,'the remembered space is isolated by account');
 assert.equal((await api.post(baseURL+'/api/logout',{headers})).status(),204);
 await page.goto(baseURL+'/');
 await page.getByLabel('Username or email',{exact:true}).fill('alice');
 await page.getByLabel('Password',{exact:true}).fill('Ourdocs123!');
 await page.getByRole('button',{name:'Sign in',exact:true}).click();
 await page.waitForURL(baseURL+researchPath);

 await page.route('**/api'+researchPath+'/documents', route=>route.fulfill({
   status:404,json:{error:'missing'},
 }));
 await page.goto(baseURL+researchPath);
 await page.waitForSelector('.failure-state');
 check(new URL(page.url()).pathname===researchPath,'explicit inaccessible spaces retain their error');
 await page.goto(baseURL+'/');
 await page.waitForURL(baseURL+'/spaces/product');
 await accountWorkspace('Product & Design').waitFor();
 check(true,'the root falls back when the remembered space is unavailable');
 await page.unroute('**/api'+researchPath+'/documents');

 await changeAccountLanguage(page, 'zh');await page.getByRole('button',{name:'切换空间',exact:true}).click();await page.getByRole('link',{name:'创建空间',exact:true}).waitFor();check(await page.getByRole('link',{name:'协作者',exact:true}).isVisible()&&await panel().getByRole('link',{name:'回收站',exact:true}).isVisible(),'switcher actions follow the selected locale');await panel().screenshot({path:join(directory,'space-switcher-chinese.png'),animations:'disabled'});
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Space switcher passed ('+checks+' assertions). Evidence: '+directory);
}catch(error){console.error(log);console.error(errors);for(const [index,context]of contexts.entries())for(const page of context.pages()){console.error(await page.locator('body').innerText());await page.screenshot({path:join(directory,'failure-'+index+'.png'),fullPage:true,animations:'disabled'});}throw error;}finally{await writeFile(join(directory,'server.log'),log);for(const context of contexts)await context.close();await closeBrowser(browser);if(server)await stopChildServer(server);}
