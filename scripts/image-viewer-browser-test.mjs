import { writeEditorCss } from './editor-css.mjs';
import assert from 'node:assert/strict';
import {spawn,spawnSync} from 'node:child_process';
import {existsSync} from 'node:fs';
import {mkdir,mkdtemp,copyFile,writeFile,readFile} from 'node:fs/promises';
import {resolve,join} from 'node:path';
import {chromium,webkit,request} from 'playwright';
import {syntaxAssets} from './syntax-assets.mjs';
import {shellAssets} from './shell-assets.mjs';
import {testPng} from './image-test-fixtures.mjs';
import {chooseBlockType} from './editor-test-actions.mjs';
import {closeBrowser,stopChildServer} from './browser-test-cleanup.mjs';
const root=resolve(import.meta.dirname,'..'),directory=await mkdtemp(join(root,'.preview/image-viewer-')),assets=join(directory,'public');
await mkdir(assets);await syntaxAssets(assets);
for(const name of ['index.html','styles.css','favicon.svg','offline-worker.js'])await copyFile(join(root,'frontend/public',name),join(assets,name));
await writeEditorCss(root, assets);await copyFile(join(root,'_build/js/release/build/ourdocs/frontend/main/main.js'),join(assets,'app.js'));await shellAssets(assets);
const port=Number(process.env.OURDOCS_VIEWER_PORT||4532),baseURL='http://127.0.0.1:'+port;
const env={...process.env,OURDOCS_DB:join(directory,'data.sqlite'),OURDOCS_ASSETS:assets,OURDOCS_PORT:String(port),OURDOCS_ORIGIN:baseURL};
for(const [key,tool]of [['OURDOCS_FFMPEG','ffmpeg'],['OURDOCS_FFPROBE','ffprobe']])if(!env[key])env[key]=spawnSync('which',[tool],{encoding:'utf8'}).stdout.trim();
const dependencies=join(root,'.preview/editor-ci-deps');
if(process.platform==='linux'&&existsSync(join(dependencies,'root'))){const architecture=process.arch==='arm64'?'aarch64-linux-gnu':'x86_64-linux-gnu';env.LD_LIBRARY_PATH=[join(dependencies,'root/usr/lib',architecture),join(dependencies,'root/lib',architecture),env.LD_LIBRARY_PATH].filter(Boolean).join(':');env.FONTCONFIG_FILE=join(dependencies,'fonts.conf');}
assert.equal(spawnSync(join(root,'_build/native/release/build/ourdocs/backend/seed/seed.exe'),[],{env,encoding:'utf8'}).status,0);
const engine=process.env.OURDOCS_VIEWER_BROWSER||'chromium',browser=await({chromium,webkit}[engine]).launch({headless:true,env}),context=await browser.newContext({serviceWorkers:"block",viewport:{width:1440,height:1000},reducedMotion:'reduce'});
if(process.env.OURDOCS_FORCE_FALLBACK==='1')await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const api=await request.newContext({baseURL,extraHTTPHeaders:{'X-Ourdocs-Request':'1'}});
let server,log='',assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
const surface=page.locator('.blocks-surface'),images=surface.locator('[data-image-attachment]'),viewer=page.locator('[data-image-viewer]'),stage=viewer.locator('[data-viewer-stage]'),picture=viewer.locator('[data-viewer-image]');
const documentPane = page.locator('[data-editor-scrollport]');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
async function ready(){await page.waitForFunction(()=>document.querySelector('[data-image-viewer]')?.dataset.viewerReady==='true');await frames();}
async function close(){await page.keyboard.press('Escape');await page.waitForFunction(()=>!document.querySelector('[data-image-viewer]')?.open);await frames();}
async function insert(name,width,height){const count=await images.count()+1,picker=page.waitForEvent('filechooser');await chooseBlockType(page,'image');await(await picker).setFiles({name,mimeType:'image/png',buffer:testPng(width,height)});await page.waitForFunction(count=>document.querySelectorAll('[data-image-attachment][data-image-status=ready]').length===count,count);await page.locator('[data-save-status=saved]').waitFor({ state: 'attached' });await surface.focus();await page.keyboard.press('ControlOrMeta+End');}
async function metadata(){return(await api.get('/api/documents/welcome')).json();}
try{
 server=spawn(join(root,'_build/native/release/build/ourdocs/backend/server/server.exe'),[],{env,stdio:['ignore','pipe','pipe']});for(const stream of [server.stdout,server.stderr])stream.on('data',value=>log+=value);
 for(let i=0;i<150;i++){if(server.exitCode!==null)throw Error(log);try{if((await fetch(baseURL+'/api/health')).ok)break;}catch{}await new Promise(done=>setTimeout(done,100));}
 await page.goto(baseURL+'/login');await page.getByLabel('Username or email',{exact:true}).fill('alice');await page.getByLabel('Password',{exact:true}).fill('Ourdocs123!');await page.getByRole('button',{name:'Sign in',exact:true}).click();await page.getByRole('button',{name:'New document',exact:true}).waitFor();await page.goto(baseURL+'/documents/welcome');await surface.waitFor();
 await api.post('/api/login',{data:{username:'alice',password:'Ourdocs123!'}});
 await surface.click();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.insertText('Reference images');await page.keyboard.press('Enter');
 await insert('wide-diagram.png',1800,1100);await insert('portrait.png',900,1400);
 check(await images.count()===2,'fixture includes two durably uploaded images');
 if (engine === 'chromium') {
   const imagePath = new URL(await images.first().locator('img').getAttribute('src'), baseURL).pathname;
   const network = await context.newCDPSession(page);
   await network.send('Network.enable');
   const requests = new Set(), statuses = new Map();
   network.on('Network.requestWillBeSent', ({ requestId, request }) => {
     if (new URL(request.url).pathname === imagePath) requests.add(requestId);
   });
   network.on('Network.responseReceivedExtraInfo', ({ requestId, statusCode }) => {
     statuses.set(requestId, statusCode);
   });
   await page.reload();
   await images.first().scrollIntoViewIfNeeded();
   await images.first().and(surface.locator('[data-image-status=ready]')).waitFor();
   check([...requests].some(id => statuses.get(id) === 304),
     'a normal refresh revalidates a cached prepared image without downloading its body again');
   await network.detach();
 }
 const before=await metadata(),first=await images.first().getAttribute('data-block-id'),second=await images.last().getAttribute('data-block-id');
 for (const [selector, label] of [['[data-image-view]', 'View image'], ['[data-image-download]', 'Download']]) {
   const action = images.first().getByRole('button', { name: label, exact: true });
   check(await action.evaluate((button, { selector, label }) =>
     button.matches(selector) && button.textContent.trim() === '' &&
     button.title === label && !!button.querySelector('[aria-hidden="true"] svg'), { selector, label }),
   label + ' is an icon button with an accessible name and hover label');
 }
 await images.first().scrollIntoViewIfNeeded();await images.first().click();await frames();check(!(await viewer.evaluate(el=>el.open)),'single click retains atomic block selection without opening the viewer');
 await images.first().dblclick();await ready();
 check(await viewer.evaluate(el=>el.matches(':modal')),'double click opens a real native modal dialog');
 check(await viewer.getAttribute('data-image-viewer')===first,'viewer targets the clicked image identity');
 check(await viewer.getByRole('button',{name:'Previous image',exact:true}).isDisabled(),'first image disables previous navigation');
 check(await page.evaluate(()=>document.activeElement?.closest('[data-image-viewer]')!==null),'native dialog moves focus into the viewer');
 let box=await picture.boundingBox(),bounds=await stage.boundingBox();
 const actual=viewer.getByRole('button',{name:'Actual size',exact:true});
 check(Math.abs(box.width-1800)<1&&await actual.textContent()==='1:1'&&await actual.getAttribute('aria-pressed')==='true','large images open at actual size and show the 1:1 state');
 await viewer.getByRole('button',{name:'Fit to window',exact:true}).click();await frames();
 const fitted=await picture.boundingBox(),fitWidth=fitted.width;
 check(fitted.width<=bounds.width+1&&fitted.height<=bounds.height+1,'fit places the whole image inside the available viewport');
 await actual.click();await frames();box=await picture.boundingBox();check(Math.abs(box.width-1800)<1,'the 1:1 button restores actual size');
 await page.mouse.move(bounds.x+bounds.width/2,bounds.y+bounds.height/2);await page.mouse.down();await page.mouse.move(bounds.x+bounds.width/2+100,bounds.y+bounds.height/2+60,{steps:6});await page.mouse.up();await frames();
 check((await picture.boundingBox()).x>box.x+50,'zoomed images can be dragged within their bounds');
 await viewer.getByRole('button',{name:'Fit to window',exact:true}).click();await frames();check(Math.abs((await picture.boundingBox()).width-fitWidth)<1,'fit restores the original viewport sizing');
 await picture.dblclick();await frames();check((await picture.boundingBox()).width>fitWidth,'double click toggles from fit to a closer image view');await picture.dblclick();await frames();check(Math.abs((await picture.boundingBox()).width-fitWidth)<1,'double click toggles back to fit without closing');
 await viewer.getByRole('button',{name:'Zoom in',exact:true}).click();await frames();check((await picture.boundingBox()).width>fitWidth,'zoom controls enlarge the image');
 await stage.hover();await page.mouse.wheel(0,-100);await frames();check((await picture.boundingBox()).width>fitWidth*1.25,'wheel zoom uses the image inspection surface');
 await page.keyboard.press('ArrowRight');await ready();check(await viewer.getAttribute('data-image-viewer')===second,'Right arrow moves to the next document image');
 check(await viewer.getByRole('button',{name:'Next image',exact:true}).isDisabled(),'last image disables next navigation');
 await page.keyboard.press('ArrowLeft');await ready();check(await viewer.getAttribute('data-image-viewer')===first,'Left arrow restores the previous image');
 await viewer.locator('[data-viewer-image]').evaluate(el=>el.dispatchEvent(new Event('error')));await viewer.getByRole('button',{name:'Try again',exact:true}).waitFor();await viewer.getByRole('button',{name:'Try again',exact:true}).click();await ready();check(true,'viewer image errors expose a retry path that restores the image');
 await page.screenshot({path:join(directory,'desktop.png')});
 const scroll = await documentPane.evaluate(pane => pane.scrollTop);
 const text = await surface.evaluate(el => document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state.text);
 await page.keyboard.type('should not edit');await page.keyboard.press('Backspace');await frames();
 check(await surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state.text)===text,'modal keyboard input cannot edit the document behind it');
 check(await documentPane.evaluate(pane => pane.scrollTop) === scroll, 'viewer interactions preserve document scroll');
 await close();check(await page.evaluate(()=>document.activeElement?.matches('.blocks-surface')||!!document.activeElement?.closest('.blocks-surface')),'closing restores focus to the invoking editor');
 await images.first().hover();const downloadButton=images.first().getByRole('button',{name:'Download',exact:true});
 check(await downloadButton.evaluate(el=>getComputedStyle(el.parentElement).opacity==='1'),'hover reveals the image download action');
 await images.first().screenshot({ path: join(directory, 'icon-actions.png') });
 const downloadEvent=page.waitForEvent('download');await downloadButton.click();const download=await downloadEvent;
 check(download.suggestedFilename()==='wide-diagram.png','download retains the original attachment filename');
 check((await readFile(await download.path())).equals(testPng(1800,1100)),'download contains original bytes instead of the prepared preview');
 check(!(await viewer.evaluate(el=>el.open)),'downloading does not open the viewer');
 await page.waitForFunction(()=>!document.querySelector('[data-image-download]').disabled);await page.route('**/attachments/*/content',route=>route.fulfill({status:503,body:'Unavailable'}));await downloadButton.click();await page.getByRole('status').filter({hasText:'This image could not be downloaded'}).waitFor();
 check(await downloadButton.isEnabled(),'failed downloads surface a message and allow retry');await page.unroute('**/attachments/*/content');
 await images.first().hover();const open=images.first().getByRole('button',{name:'View image',exact:true});await open.focus();await page.keyboard.press('Enter');await ready();await viewer.getByRole('button',{name:'Close image viewer',exact:true}).click();await frames();check(await open.evaluate(el=>el===document.activeElement),'keyboard opener regains native focus after close');
 await open.click();await ready();await page.mouse.click(2,2);await frames();check(!(await viewer.evaluate(el=>el.open)),'clicking the backdrop dismisses the viewer');
 await page.setViewportSize({width:390,height:844});await images.first().scrollIntoViewIfNeeded();await images.first().getByRole('button',{name:'View image',exact:true}).click();await ready();bounds=await viewer.boundingBox();check(bounds.width<=390&&bounds.height<=844,'mobile viewer fits the viewport');
 check(await viewer.locator('button').evaluateAll(nodes=>nodes.every(el=>{const box=el.getBoundingClientRect();return box.width>=44&&box.height>=44;})),'mobile controls retain usable 44px targets');
 await page.screenshot({path:join(directory,'mobile.png')});await close();
 const after=await metadata();check(before.content.state===after.content.state&&before.content.revision===after.content.revision,'inspection leaves durable content and revisions unchanged');
 await page.setViewportSize({width:1440,height:1000});await images.first().click();
 const fragment=await images.first().evaluate(el=>{const data=new DataTransfer();el.dispatchEvent(new ClipboardEvent('copy',{clipboardData:data,bubbles:true,cancelable:true}));return JSON.parse(data.getData('application/x-ourdocs-fragment+json'));});
 const source=fragment.blocks[0],quoted=structuredClone(source),inside=structuredClone(source);quoted[1]='quoted-image';inside[1]='cell-image';
 const description = '长图片描述里包含中文和较长的英文词。'.repeat(30) + 'UnbrokenDescription'.repeat(16);
 quoted[2][1].alt = description;
 const table=['Table','fixture-table',{rows:['r'],columns:[{id:'c',width:720}],cells:{'fixture-table|r|c':[inside]},header_row:false,header_column:false,alignment:'Center',cell_styles:{},row_heights:{},merges:[]}];
 const nested={version:1,blocks:[['Quote','fixture-quote',[quoted]],table],open_start:false,open_end:false};
 await surface.focus();await page.keyboard.press('ControlOrMeta+a');await surface.evaluate((el,fragment)=>{const data=new DataTransfer();data.setData('application/x-ourdocs-fragment+json',JSON.stringify(fragment));el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:data,bubbles:true,cancelable:true}));},nested);
 await page.waitForFunction(()=>document.querySelector('blockquote [data-image-attachment][data-image-status=ready]')&&document.querySelector('[data-table-cell] [data-image-attachment][data-image-status=ready]'));
 await surface.locator('blockquote [data-image-view]').click();await ready();
 check(await viewer.evaluate(el=>el.matches(':modal')&&getComputedStyle(el).opacity==='1'),'quoted images open in the top layer at full opacity');
 for (const viewport of [{ width: 1440, height: 1000 }, { width: 390, height: 844 }]) {
   await page.setViewportSize(viewport);
   await frames();
   const geometry = await viewer.evaluate(el => {
     const dialog = el.getBoundingClientRect(), stage = el.querySelector('[data-viewer-stage]').getBoundingClientRect();
     const image = el.querySelector('[data-viewer-image]').getBoundingClientRect();
     const controls = el.querySelector('.image-viewer-controls').getBoundingClientRect();
     const close = el.querySelector('[data-viewer-action="close"]').getBoundingClientRect();
     const title = el.querySelector('.image-viewer-title'), size = title.getBoundingClientRect();
     return {
       leftMargin: stage.left - dialog.left, rightMargin: dialog.right - stage.right,
       imageOffset: image.left + image.width / 2 - (stage.left + stage.width / 2),
       controlsOffset: controls.left + controls.width / 2 - (dialog.left + dialog.width / 2),
       lines: size.height / parseFloat(getComputedStyle(title).lineHeight),
       clipped: title.scrollHeight > title.clientHeight,
       title: title.title, closeFits: close.left >= size.right && close.right <= dialog.right,
     };
   });
   check(Math.abs(geometry.leftMargin - geometry.rightMargin) < 1 &&
     Math.abs(geometry.imageOffset) < 1 && Math.abs(geometry.controlsOffset) < 1,
   'the preview and toolbar stay centered with a long description at ' + viewport.width + 'px');
   check(Math.abs(geometry.lines - 3) < .1 && geometry.clipped &&
     geometry.title === description && geometry.closeFits,
   'the long description keeps three visible lines and the close button stays in view at ' + viewport.width + 'px');
   await page.screenshot({ path: join(directory, 'long-description-' + viewport.width + '.png') });
 }
 await close();
 await page.setViewportSize({ width: 1440, height: 1000 });
 await surface.locator('[data-table-cell] [data-image-view]').click();await ready();check(await viewer.evaluate(el=>el.matches(':modal')),'table-cell images open without clipping to the cell');
 const nestedId=await viewer.getAttribute('data-image-viewer');await page.keyboard.press('ArrowLeft');await ready();check(await viewer.getAttribute('data-image-viewer')!==nestedId,'gallery navigation follows quote and table-cell images in document order');await close();
 await surface.locator('[data-table-cell] [data-image-view]').click();await ready();
 const current=await viewer.getAttribute('data-image-viewer');await page.evaluate(id=>{const manager=document[Symbol.for('ourdocs.blocks.input.v1')],entry=manager.entries.get(document.querySelector('.blocks-surface').id),leaf=entry.state.leaves.find(leaf=>leaf.id===id);entry.callback(JSON.stringify({kind:'select',start:0,end:0,text:'',anchor:leaf.start,focus:leaf.start+1}));entry.callback(JSON.stringify({kind:'backspace',start:0,end:0,text:'',anchor:0,focus:0}));},current);
 await page.waitForFunction(()=>!document.querySelector('[data-image-viewer]').open);check(true,'removing the active image closes its stale viewer');
 check(errors.length===0,'no browser exceptions: '+errors.join('; '));
 console.log('Image viewer passed ('+assertions+' assertions; '+engine+(process.env.OURDOCS_FORCE_FALLBACK==='1'?'; compatibility':'')+'). Evidence: '+directory);
}catch(error){console.error(log);console.error(errors);await page.screenshot({path:join(directory,'failure.png')});throw error;}finally{await api.dispose();await context.close();await closeBrowser(browser);if(server)await stopChildServer(server);}
