import { writeEditorCss } from './editor-css.mjs';
import assert from 'node:assert/strict';
import {spawn,spawnSync} from 'node:child_process';
import {once} from 'node:events';
import {existsSync} from 'node:fs';
import {copyFile,mkdir,mkdtemp} from 'node:fs/promises';
import {resolve,join} from 'node:path';
import {chromium,request} from 'playwright';
import {syntaxAssets} from './syntax-assets.mjs';
import {shellAssets} from './shell-assets.mjs';
import {closeBrowser,stopChildServer} from './browser-test-cleanup.mjs';
const root=resolve(import.meta.dirname,'..'),directory=await mkdtemp(join(root,'.preview/todo-persistence-')),assets=join(directory,'public');await mkdir(assets);await syntaxAssets(assets);
for(const file of ['index.html','styles.css','favicon.svg','offline-worker.js'])await copyFile(join(root,'frontend/public',file),join(assets,file));
await writeEditorCss(root, assets);await copyFile(join(root,'_build/js/release/build/ourdocs/frontend/main/main.js'),join(assets,'app.js'));await shellAssets(assets);
const port=Number(process.env.OURDOCS_TODO_PORT||4528),baseURL='http://127.0.0.1:'+port,env={...process.env,OURDOCS_DB:join(directory,'data.sqlite'),OURDOCS_ASSETS:assets,OURDOCS_PORT:String(port)};
const dependencies=join(root,'.preview/editor-ci-deps');
if(process.platform==='linux'&&existsSync(join(dependencies,'root'))){
 const architecture=process.arch==='arm64'?'aarch64-linux-gnu':'x86_64-linux-gnu';
 env.LD_LIBRARY_PATH=[join(dependencies,'root/usr/lib',architecture),join(dependencies,'root/lib',architecture),env.LD_LIBRARY_PATH].filter(Boolean).join(':');
 env.FONTCONFIG_FILE=join(dependencies,'fonts.conf');
}
assert.equal(spawnSync(join(root,'_build/native/release/build/ourdocs/backend/seed/seed.exe'),[],{env,encoding:'utf8'}).status,0);
let server,serverLog='';
async function start(){server=spawn(join(root,'_build/native/release/build/ourdocs/backend/server/server.exe'),[],{env,stdio:['ignore','pipe','pipe']});server.stdout.on('data',value=>serverLog+=value);server.stderr.on('data',value=>serverLog+=value);for(let i=0;i<150;i++){if(server.exitCode!==null)throw Error(serverLog);try{if((await fetch(baseURL+'/api/health')).ok)return;}catch{}await new Promise(done=>setTimeout(done,100));}throw Error('Server did not start: '+serverLog);}
async function stop(){if(server)await stopChildServer(server);}
const browser=await chromium.launch({headless:true,env}),context=await browser.newContext({viewport:{width:1440,height:1000}});if(process.env.OURDOCS_FORCE_FALLBACK==='1')await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),errors=[];page.on('pageerror',error=>{errors.push(error.message);console.log('BROWSER ERROR',error.stack);});const api=await request.newContext({baseURL,extraHTTPHeaders:{'X-Ourdocs-Request':'1'}});
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
try{
 await start();await api.post('/api/login',{data:{username:'alice',password:'Ourdocs123!'}});const response=await api.post('/api/spaces/product/documents',{data:{request_id:'aabbccddaabbccddaabbccddaabbccd1',title:'Todo persistence'}});assert.ok(response.ok(),await response.text());const document=await response.json();
 await page.goto(baseURL+'/login');await page.getByLabel('Username or email',{exact:true}).fill('alice');await page.getByLabel('Password',{exact:true}).fill('Ourdocs123!');await page.getByRole('button',{name:'Sign in',exact:true}).click();await page.getByRole('button',{name:'New document',exact:true}).waitFor();await page.goto(baseURL+'/documents/'+document.id);
 const surface=page.locator('.blocks-surface'),tasks=surface.locator('[data-todo-content]'),boxes=surface.locator('[data-todo-checkbox]');await surface.click();await surface.pressSequentially('- [ ] Review the proposal');await tasks.first().waitFor();await page.keyboard.press('Enter');await page.keyboard.insertText('Share the decision');await page.keyboard.press('Tab');await page.keyboard.press('End');await page.keyboard.press('Enter');await page.keyboard.insertText('Notify the team');
 await boxes.first().check();await page.waitForFunction(()=>document.querySelector('[data-todo-content]')?.dataset.todoChecked==='true'&&document.querySelectorAll('[data-todo-content]').length===3&&document.querySelector('[data-save-status=saved]'));
 const saved=await(await api.get('/api/documents/'+document.id)).json();check(saved.content.schema_version===9,'todo persistence activates schema 9');
 const ids=await tasks.evaluateAll(nodes=>nodes.map(node=>node.dataset.blockId));
 async function restored(){await boxes.nth(2).waitFor();check(await boxes.first().isChecked()&&!(await boxes.nth(1).isChecked()),'completion restores independently per item');check(await tasks.allTextContents().then(values=>values.join('|')==='Review the proposal|Share the decision|Notify the team'),'task text survives save and reload');check(await tasks.evaluateAll(nodes=>nodes.map(node=>node.dataset.listDepth).join(','))==='0,1,1','nested task levels restore');check(await tasks.evaluateAll(nodes=>nodes.map(node=>node.dataset.blockId)).then(values=>JSON.stringify(values)===JSON.stringify(ids)),'task identities survive durable restoration');}
 await page.reload();await restored();await stop();await start();await page.reload();await restored();
 await boxes.first().uncheck();await page.waitForFunction(()=>document.querySelector('[data-todo-content]')?.dataset.todoChecked==='false'&&document.querySelector('[data-save-status=saved]'));await page.reload();await boxes.first().waitFor();check(!(await boxes.first().isChecked()),'restored completion remains editable and saves again');
 const current=await(await api.get('/api/documents/'+document.id)).json();const old=await api.put('/api/documents/'+document.id+'/state',{data:{state:current.content.state,schema_version:8,revision:current.content.revision}});check(!old.ok(),'older writers cannot save a task document silently');
 check(errors.length===0,'no browser exceptions: '+errors.join('; '));console.log('Todo persistence passed ('+assertions+' assertions).');
}finally{await context.close();await closeBrowser(browser);await api.dispose();await stop();}
