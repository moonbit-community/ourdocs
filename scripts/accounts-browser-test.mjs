import { writeEditorCss } from './editor-css.mjs';
import assert from 'node:assert/strict';
import {spawn,spawnSync} from 'node:child_process';
import {mkdir,mkdtemp,copyFile,readFile,readdir,writeFile} from 'node:fs/promises';
import {resolve,join} from 'node:path';
import {existsSync} from 'node:fs';
import {chromium,request} from 'playwright';
import {syntaxAssets} from './syntax-assets.mjs';
import {shellAssets} from './shell-assets.mjs';
import {closeBrowser,stopChildServer} from './browser-test-cleanup.mjs';
const root=resolve(import.meta.dirname,'..'),directory=await mkdtemp(join(root,'.preview/accounts-')),assets=join(directory,'public'),mail=join(directory,'mail');await mkdir(assets);await syntaxAssets(assets);
for(const file of ['index.html','styles.css','favicon.svg','offline-worker.js'])await copyFile(join(root,'frontend/public',file),join(assets,file));
await writeEditorCss(root, assets);await copyFile(join(root,'_build/js/release/build/ourdocs/frontend/main/main.js'),join(assets,'app.js'));await shellAssets(assets);
const port=Number(process.env.OURDOCS_ACCOUNT_PORT||4546),baseURL='http://127.0.0.1:'+port,env={...process.env,OURDOCS_DB:join(directory,'data.sqlite'),OURDOCS_ASSETS:assets,OURDOCS_PORT:String(port),OURDOCS_MAIL_TRANSPORT:'file',OURDOCS_MAIL_DIR:mail,OURDOCS_ORIGIN:baseURL};
const dependencies=join(root,'.preview/editor-ci-deps');if(process.platform==='linux'&&existsSync(join(dependencies,'root'))){const arch=process.arch==='arm64'?'aarch64-linux-gnu':'x86_64-linux-gnu';env.LD_LIBRARY_PATH=[join(dependencies,'root/usr/lib',arch),join(dependencies,'root/lib',arch),env.LD_LIBRARY_PATH].filter(Boolean).join(':');env.FONTCONFIG_FILE=join(dependencies,'fonts.conf');}
assert.equal(spawnSync(join(root,'_build/native/release/build/ourdocs/backend/seed/seed.exe'),[],{env,encoding:'utf8'}).status,0);
const browser=await chromium.launch({headless:true,env}),contexts=[],errors=[];let server,log='',checks=0;const check=(value,message)=>{assert.ok(value,message);checks++;};
async function pageFor(){const context=await browser.newContext({serviceWorkers:'block',viewport:{width:1440,height:1000}});contexts.push(context);const page=await context.newPage();page.on('pageerror',error=>errors.push(error.message));return page;}
async function email(recipient,subject){for(let i=0;i<100;i++){for(const name of await readdir(mail).catch(()=>[])){const body=await readFile(join(mail,name),'utf8');if(body.includes('To: '+recipient)&&body.includes('Subject: '+subject))return body;}await new Promise(done=>setTimeout(done,100));}throw Error('Mail not delivered for '+recipient+' / '+subject);}
async function register(page,username){
 await page.goto(baseURL+'/register');
 const usernameField=page.getByLabel('Username',{exact:true});
 const displayNameField=page.getByLabel('Display name',{exact:true});
 await usernameField.fill(username);
 await displayNameField.fill(username+' Team');
 for(const [field,help] of [
  [usernameField,'Your unique sign-in name. Others can mention you as @username.'],
  [displayNameField,'Others see this name in documents and comments.'],
 ]){
  check(await page.getByText(help,{exact:true}).isVisible(),'registration guidance stays visible after typing');
  const description=await field.evaluate(input => document.getElementById(input.getAttribute('aria-describedby'))?.textContent);
  check(description===help,'the input exposes its own registration guidance');
 }
 for (const theme of ['light', 'dark']) {
  await page.emulateMedia({ colorScheme: theme });
  await page.waitForFunction(theme => document.documentElement.dataset.theme === theme, theme);
  await usernameField.press('Tab');
  check(await displayNameField.evaluate(input => {
   const style = getComputedStyle(input);
   const rgb = style.borderBottomColor.match(/\d+/g).map(Number);
   return input === document.activeElement && input.matches(':focus-visible') &&
    style.outlineOffset === '-1px' && style.outlineColor === 'rgba(0, 0, 0, 0)' &&
    style.borderBottomWidth === '1px' && Math.max(...rgb) - Math.min(...rgb) <= 25;
  }), `the ${theme} registration input keeps a quiet inset keyboard focus cue`);
  await displayNameField.press('End');
  await page.screenshot({path:join(directory,`register-focus-${theme}.png`),fullPage:true});
 }
 await page.emulateMedia({forcedColors:'active'});
 check(await displayNameField.evaluate(input => getComputedStyle(input).outlineColor !== 'rgba(0, 0, 0, 0)'),
  'forced colors restore a visible outline');
 await page.emulateMedia({colorScheme:null,forcedColors:null});
 await page.getByLabel('Email',{exact:true}).fill(username+'@example.com');
 await page.getByLabel('New password',{exact:true}).fill('PasswordForTesting123!');
 await page.getByRole('button',{name:'Create account',exact:true}).click();
 await page.getByLabel('Verification code',{exact:true}).waitFor();
 const body=await email(username+'@example.com','Verify your Ourdocs account');
 await page.getByLabel('Verification code',{exact:true}).fill(body.match(/code is: ([a-f0-9]{32})/)[1]);
 await page.getByRole('button',{name:'Verify and create account',exact:true}).click();
 await page.getByRole('button',{name:'New document',exact:true}).waitFor();
}
try{
 server=spawn(join(root,'_build/native/release/build/ourdocs/backend/server/server.exe'),[],{env,stdio:['ignore','pipe','pipe']});for(const stream of [server.stdout,server.stderr])stream.on('data',data=>log+=data);
 for(let i=0;i<100;i++){if(server.exitCode!==null)throw Error(log);try{if((await fetch(baseURL+'/api/health')).ok)break;}catch{}await new Promise(done=>setTimeout(done,100));}
 const unprotected=await request.newContext({baseURL});
 for(const path of ['/api/register','/api/register/verify','/api/password/forgot','/api/password/reset','/api/spaces','/api/spaces/product/invitations','/api/spaces/product/invitations/invalid/revoke','/api/invitations/invalid/accept']){
  check((await unprotected.post(path,{data:{}})).status()===403,path+' requires the same-origin request header');
 }
 check((await unprotected.post('/api/register',{headers:{'X-Ourdocs-Request':'1','Sec-Fetch-Site':'cross-site'},data:{}})).status()===403,'cross-site account mutations are rejected');await unprotected.dispose();
 const owner=await pageFor();await owner.goto(baseURL+'/login');await owner.getByLabel('Username or email',{exact:true}).waitFor();check(await owner.getByText('alice',{exact:true}).count()===1,'demo login remains available');await register(owner,'new-owner');
 check((await owner.locator('.space-option-caption').allTextContents()).some(text=>text.includes('Personal')),'registration creates an owned personal space');check(await owner.locator('.document-table tbody tr').count()===0,'a new account cannot see demo documents');
 await owner.getByRole('button',{name:'Switch space',exact:true}).click();await owner.getByRole('link',{name:'Create space',exact:true}).click();await owner.getByLabel('Space name',{exact:true}).fill('Project Atlas');await owner.getByLabel('Description (optional)',{exact:true}).fill('Shared decisions and notes');await owner.getByRole('button',{name:'Create space',exact:true}).click();await owner.getByRole('heading',{name:'Project Atlas',exact:true}).waitFor();const space=owner.url().split('/').at(-1);
 check(await owner.locator('.space-option').count()===2,'created spaces join the space switcher');await owner.getByRole('button',{name:'Switch space',exact:true}).click();await owner.getByRole('link',{name:'Collaborators',exact:true}).click();await owner.getByRole('heading',{name:'Invite a collaborator',exact:true}).waitFor();
 const recovery=await request.newContext({baseURL,extraHTTPHeaders:{'X-Ourdocs-Request':'1'}});
 const unknown=await recovery.post('/api/password/forgot',{data:{email:'missing@example.com'}});check(unknown.status()===202&&JSON.stringify(await unknown.json())==='{"sent":true}','unknown recovery accounts receive the same response without any code');
 check((await recovery.post('/api/register',{data:{username:'new-owner',display_name:'Duplicate',email:'other@example.com',password:'PasswordForTesting123!'}})).status()===409,'duplicate usernames cannot replace a registered account');await recovery.dispose();
 await owner.getByLabel('Email',{exact:true}).fill('new-invited@example.com');await owner.getByRole('button',{name:'Send invitation',exact:true}).click();await owner.getByRole('region',{name:'Notifications',exact:true}).getByText('Invitation sent.',{exact:false}).waitFor();const invitation=await email('new-invited@example.com','Invitation to an Ourdocs space'),token=invitation.match(/\/invitations\/([a-f0-9]{32})/)[1];
 check(await owner.getByText('new-invited@example.com',{exact:true}).count()===1,'owner sees the pending invitation');
 const abandoned=await pageFor();await abandoned.goto(baseURL+'/invitations/'+token);await abandoned.getByLabel('Username or email',{exact:true}).fill('alice');await abandoned.getByLabel('Password',{exact:true}).fill('Ourdocs123!');await abandoned.getByRole('button',{name:'Sign in',exact:true}).click();await abandoned.getByRole('heading',{name:'You have been invited',exact:true}).waitFor();await abandoned.getByText('This invitation has expired, was revoked, or belongs to a different email.',{exact:false}).waitFor();await abandoned.locator('#account-menu-trigger').click();await abandoned.getByRole('menuitem',{name:'Sign out',exact:true}).click();await abandoned.getByLabel('Username or email',{exact:true}).fill('alice');await abandoned.getByLabel('Password',{exact:true}).fill('Ourdocs123!');await abandoned.getByRole('button',{name:'Sign in',exact:true}).click();await abandoned.getByRole('heading',{name:'Product & Design',exact:true}).waitFor();check(new URL(abandoned.url()).pathname==='/spaces/product','an abandoned wrong-account invitation does not trap subsequent sign-ins');
 const invited=await pageFor();await invited.goto(baseURL+'/invitations/'+token);await invited.getByRole('link',{name:'Create account',exact:true}).click();await invited.getByRole('heading',{name:'Create your account',exact:true}).waitFor();await invited.getByLabel('Username',{exact:true}).fill('new-invited');await invited.getByLabel('Display name',{exact:true}).fill('Invited Reader');await invited.getByLabel('Email',{exact:true}).fill('new-invited@example.com');await invited.getByLabel('New password',{exact:true}).fill('PasswordForTesting123!');await invited.getByRole('button',{name:'Create account',exact:true}).click();const verify=await email('new-invited@example.com','Verify your Ourdocs account');await invited.getByLabel('Verification code',{exact:true}).fill(verify.match(/code is: ([a-f0-9]{32})/)[1]);await invited.getByRole('button',{name:'Verify and create account',exact:true}).click();await invited.getByRole('button',{name:'Accept invitation',exact:true}).waitFor();await invited.getByRole('button',{name:'Accept invitation',exact:true}).click();await invited.waitForURL(baseURL+'/spaces/'+space);await invited.getByRole('heading',{name:'Project Atlas',exact:true}).waitFor();
 check(invited.url().endsWith('/spaces/'+space),'invited signup resumes and accepts the invitation');await invited.waitForFunction(()=>document.querySelectorAll('.space-option').length===2);check(await invited.locator('.space-option').count()===2,'joining keeps the invited account personal space');
 await invited.getByRole('button',{name:'Switch space',exact:true}).click();await invited.getByRole('link',{name:'Collaborators',exact:true}).click();await invited.getByText('Only the space owner can invite collaborators.',{exact:true}).waitFor();check(await invited.getByRole('button',{name:'Send invitation',exact:true}).count()===0,'members cannot invite other users');
 await owner.reload();await owner.getByText('Invited Reader',{exact:true}).waitFor();check(true,'accepted collaborator appears in the member list');
 const outsider=await request.newContext({baseURL,extraHTTPHeaders:{'X-Ourdocs-Request':'1'}});await outsider.post('/api/login',{data:{username:'bob',password:'Ourdocs123!'}});check((await outsider.get('/api/spaces/'+space+'/documents')).status()===404,'space access stays private from demo outsiders');check((await outsider.post('/api/spaces/'+space+'/invitations',{data:{email:'outside@example.com'}})).status()===403,'invitation API enforces owner authorization');await outsider.dispose();
 await owner.locator('#account-menu-trigger').click();await owner.getByRole('menuitem',{name:'Sign out',exact:true}).click();await owner.getByRole('link',{name:'Forgot password?',exact:true}).click();await owner.getByLabel('Email',{exact:true}).fill('new-owner@example.com');await owner.getByRole('button',{name:'Send reset code',exact:true}).click();await owner.getByLabel('Verification code',{exact:true}).waitFor();const reset=await email('new-owner@example.com','Reset your Ourdocs password');await owner.getByLabel('Verification code',{exact:true}).fill(reset.match(/code is: ([a-f0-9]{32})/)[1]);await owner.getByLabel('New password',{exact:true}).fill('NewAccountPassword123!');await owner.getByRole('button',{name:'Reset password',exact:true}).click();await owner.getByRole('heading',{name:'Your password has been reset',exact:true}).waitFor();await owner.getByRole('link',{name:'Sign in',exact:true}).click();await owner.getByLabel('Username or email',{exact:true}).fill('new-owner@example.com');await owner.getByLabel('Password',{exact:true}).fill('NewAccountPassword123!');await owner.getByRole('button',{name:'Sign in',exact:true}).click();await owner.getByRole('button',{name:'New document',exact:true}).waitFor();check(true,'email login works after password reset');

 const headers = {'X-Ourdocs-Request':'1'};
 const password = 'NewAccountPassword123!';
 const identity = await request.newContext({baseURL, extraHTTPHeaders:headers});
 const initialUser = await (await owner.request.get(baseURL + '/api/me')).json();
 check((await identity.get('/api/account/emails')).status() === 401, 'linked email addresses require a session');
 for (const endpoint of ['username', 'emails/request', 'emails/verify', 'emails/remove']) {
  check((await owner.request.post(baseURL + '/api/account/' + endpoint, {data:{}})).status() === 403,
   `${endpoint} requires the guarded mutation header`);
 }
 await owner.locator('#account-menu-trigger').click();
 await owner.getByRole('menuitem',{name:'Personal settings',exact:true}).click();
 const editUsername = owner.getByRole('button',{name:'Change username',exact:true});
 await editUsername.click();
 const newUsername = owner.getByLabel('New username',{exact:true});
 check(await newUsername.evaluate(input => input === document.activeElement), 'the username form moves focus to its first field');
 await newUsername.fill('atlas-owner');
 await owner.getByLabel('Current password',{exact:true}).fill('IncorrectPassword');
 const saveUsername = owner.getByRole('button',{name:'Save new username',exact:true});
 await saveUsername.click();
 await owner.getByRole('alert').getByText('The current password is incorrect.',{exact:true}).waitFor();
 await owner.getByLabel('Current password',{exact:true}).fill(password);
 await saveUsername.click();
 await owner.locator('#current-username').getByText('@atlas-owner',{exact:true}).waitFor();
 const renamedUser = await (await owner.request.get(baseURL + '/api/me')).json();
 check(renamedUser.id === initialUser.id && renamedUser.username === 'atlas-owner', 'renaming preserves the session and account ID');
 await owner.reload();
 await owner.getByText('You’ve used your one username change.',{exact:true}).waitFor();
 check(await editUsername.count() === 0,'the edit is unavailable after reload');
 const secondChange = await owner.request.post(baseURL + '/api/account/username', {
  headers,data:{username:'another-owner',current:password},
 });
 check(secondChange.status() === 409 && (await secondChange.json()).error === 'account.usernameAlreadyChanged',
  'a second change is rejected by the API');
 check((await identity.post('/api/login',{data:{username:'new-owner',password}})).status() === 401,
  'the old username no longer signs in to the renamed account');
 check((await identity.post('/api/login',{data:{username:'atlas-owner',password}})).status() === 200,
  'the new username signs in with the same password');
 await identity.dispose();

 await owner.getByRole('link',{name:'Manage email addresses',exact:true}).click();
 const emailSettings = owner.locator('.settings-section').filter({has:owner.getByRole('heading',{name:'Email addresses',exact:true})});
 const addEmail = emailSettings.getByRole('button',{name:'Add email',exact:true});
 await addEmail.click();
 await emailSettings.getByLabel('Email',{exact:true}).fill('atlas-alias@example.com');
 await emailSettings.getByLabel('Current password',{exact:true}).fill(password);
 await emailSettings.getByRole('button',{name:'Send verification code',exact:true}).click();
 const verifyEmail = emailSettings.getByLabel('Verification code',{exact:true});
 await verifyEmail.waitFor();
 check(await verifyEmail.evaluate(input => input === document.activeElement && input.autocomplete === 'one-time-code'),
  'email verification focuses the single autofillable code field');
 const binding = await email('atlas-alias@example.com','Verify an email address for Ourdocs');
 await verifyEmail.fill(binding.match(/code is: ([a-f0-9]{32})/)[1]);
 await emailSettings.getByRole('button',{name:'Verify and link email',exact:true}).click();
 await emailSettings.getByText('atlas-alias@example.com',{exact:true}).waitFor();
 await owner.reload();
 await emailSettings.getByText('atlas-alias@example.com',{exact:true}).waitFor();
 const aliases = await (await owner.request.get(baseURL + '/api/account/emails')).json();
 check(aliases.length === 2 && aliases[0].address === 'new-owner@example.com' && aliases[0].primary,
  'both verified addresses persist and the original remains primary');
 await emailSettings.getByRole('button',{name:'Remove new-owner@example.com',exact:true}).click();
 await emailSettings.getByLabel('Current password',{exact:true}).fill(password);
 await emailSettings.getByRole('button',{name:'Remove email',exact:true}).click();
 await emailSettings.getByText('Add another verified address before removing this one.',{exact:true}).waitFor();
 check((await (await owner.request.get(baseURL + '/api/account/emails')).json())[0].primary,
  'removing the primary email promotes the remaining address');
 const aliasLogin = await pageFor();
 await aliasLogin.goto(baseURL + '/login');
 await aliasLogin.getByLabel('Username or email',{exact:true}).fill('new-owner@example.com');
 await aliasLogin.getByLabel('Password',{exact:true}).fill(password);
 await aliasLogin.getByRole('button',{name:'Sign in',exact:true}).click();
 await aliasLogin.getByRole('alert').getByText('Incorrect sign-in details. Please try again.',{exact:true}).waitFor();
 await aliasLogin.getByLabel('Username or email',{exact:true}).fill('ATLAS-ALIAS@example.com');
 await aliasLogin.getByRole('button',{name:'Sign in',exact:true}).click();
 await aliasLogin.getByRole('button',{name:'New document',exact:true}).waitFor();
 const aliasUser = await (await aliasLogin.request.get(baseURL + '/api/me')).json();
 check(aliasUser.id === initialUser.id,
  'the remaining address signs in case-insensitively to the same account');
 await owner.setViewportSize({width:390,height:844});
 await owner.screenshot({path:join(directory,'account-email-mobile.png'),fullPage:true});
 check(await owner.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'the email settings fit on mobile');
 await owner.setViewportSize({width:1440,height:1000});

 await owner.screenshot({path:join(directory,'workspace.png'),fullPage:true});await owner.goto(baseURL+'/register');await owner.locator('#account-menu-trigger').click();await owner.getByRole('menuitem',{name:'Sign out',exact:true}).click();await owner.goto(baseURL+'/register');await owner.screenshot({path:join(directory,'register-desktop.png'),fullPage:true});await owner.setViewportSize({width:390,height:844});await owner.screenshot({path:join(directory,'register-mobile.png'),fullPage:true});
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Account and space flows passed ('+checks+' assertions). Evidence: '+directory);
}catch(error){console.error(log);console.error(errors);for(const [index,context]of contexts.entries())for(const page of context.pages()){console.error(await page.locator('body').innerText());await page.screenshot({path:join(directory,'failure-'+index+'.png'),fullPage:true});}throw error;}finally{await writeFile(join(directory,'server.log'),log);for(const context of contexts)await context.close();await closeBrowser(browser);if(server)await stopChildServer(server);}
