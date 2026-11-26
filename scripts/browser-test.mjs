import assert from 'node:assert/strict';
import { mkdir } from 'node:fs/promises';
import { resolve } from 'node:path';
import { chromium, request } from 'playwright';

const baseURL = process.env.OURDOCS_URL || 'http://127.0.0.1:4500';
const output = resolve(process.env.OURDOCS_SCREENSHOTS || '.preview/screenshots');
const browser = await chromium.launch({
  headless: true,
  ...(process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}),
});
const errors = [];
const headers = { 'X-Ourdocs-Request': '1' };
const api = await request.newContext({ baseURL, extraHTTPHeaders: headers });
await mkdir(output, { recursive: true });
let assertions = 0;
function check(value, description) { assert.ok(value, description); assertions++; }
async function capture(page, name) {
  await page.mouse.move(0, 0);
  await page.evaluate(() => window.scrollTo(0, 0));
  check(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth), `${name}: no horizontal overflow`);
  await page.screenshot({ path: resolve(output, `${name}.png`), fullPage: true, animations: 'disabled' });
}
async function login(page, username) {
  await page.goto(`${baseURL}/login`);
  await page.getByLabel('Username or email', { exact: true }).fill(username);
  await page.getByLabel('Password', { exact: true }).fill('Ourdocs123!');
  await page.getByRole('button', { name: 'Sign in', exact: true }).click();
  await page.getByRole('heading', { name: username === 'bob' ? 'Engineering' : 'Product & Design', exact: true }).waitFor();
}

try {
  check((await api.get('/')).status() === 200, 'application root serves the interface');
  check((await api.get('/api/me')).status() === 401, 'anonymous identity is rejected');
  check((await api.get('/api/documents/welcome')).status() === 401, 'anonymous document access is rejected');
  const unprotected = await request.newContext({ baseURL });
  check((await unprotected.post('/api/login', { data: { username: 'alice', password: 'Ourdocs123!' } })).status() === 403, 'cross-origin simple requests cannot sign in');
  await unprotected.dispose();
  check((await api.post('/api/login', { data: { username: 'alice', password: 'wrong' } })).status() === 401, 'wrong credentials are rejected');
  const signedIn = await api.post('/api/login', { data: { username: 'alice', password: 'Ourdocs123!' } });
  check(signedIn.status() === 200, 'valid credentials sign in');
  const cookie = signedIn.headers()['set-cookie'];
  check(cookie.includes('HttpOnly') && cookie.includes('SameSite=Lax') && cookie.includes('Max-Age=604800'), 'session cookie has expected attributes');
  check(!JSON.stringify(await signedIn.json()).includes('password'), 'identity does not expose credential material');
  const docs = await api.get('/api/spaces/product/documents');
  check(docs.status() === 200 && (await docs.json()).documents.length === 4, 'member can list documents');
  check(docs.headers()['cache-control'] === 'no-store', 'private data is not cached');
  check((await api.get('/api/spaces/engineering/documents')).status() === 404, 'other space cannot be listed');
  check((await api.get('/api/documents/architecture')).status() === 404, 'other space document cannot be read');
  const content = (await (await api.get('/api/documents/welcome')).json()).content;
  check(content.schema_version === 1 && content.revision > 0 && content.state.length > 0, 'document returns versioned CRDT state');
  check((await api.get('/api/missing')).status() === 404, 'missing API returns 404 instead of SPA');
  await api.post('/api/logout');
  check((await api.get('/api/me')).status() === 401, 'sign out revokes identity');
  const replay = await request.newContext({ baseURL, extraHTTPHeaders: { Cookie: cookie.split(';')[0] } });
  check((await replay.get('/api/me')).status() === 401, 'revoked token cannot be replayed');
  await replay.dispose();

  const context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, locale: 'en-US', reducedMotion: 'reduce' });
  const page = await context.newPage();
  page.on('pageerror', error => errors.push(error.message));
  await page.goto(`${baseURL}/login`);
  await page.getByRole('heading', { name: 'Welcome to ourdocs' }).waitFor();
  check(await page.locator('html').getAttribute('lang') === 'en', 'English is the initial locale');
  await capture(page, 'login-en');
  await page.locator('#chrome-language-trigger').click(); await page.getByRole('option', {name:'中文',exact:true}).click();
  await page.getByRole('heading', { name: '欢迎使用 ourdocs' }).waitFor();
  await capture(page, 'login-zh');
  await page.reload();
  await page.getByLabel('用户名或邮箱', { exact: true }).waitFor();
  check(await page.locator('html').getAttribute('lang') === 'zh-CN', 'language survives reload');
  await page.locator('#chrome-language-trigger').click(); await page.getByRole('option', {name:'English',exact:true}).click();
  await page.getByLabel('Username or email', { exact: true }).fill('alice');
  await page.getByLabel('Password', { exact: true }).fill('wrong');
  await page.locator('#chrome-language-trigger').click(); await page.getByRole('option', {name:'中文',exact:true}).click();
  check(await page.getByLabel('用户名或邮箱', { exact: true }).inputValue() === 'alice' && await page.getByLabel('密码', { exact: true }).inputValue() === 'wrong', 'locale changes preserve component-local form state');
  await page.locator('#chrome-language-trigger').click(); await page.getByRole('option', {name:'English',exact:true}).click();
  await page.getByRole('button', { name: 'Sign in', exact: true }).click();
  await page.getByRole('alert').filter({ hasText: 'Incorrect sign-in details.' }).waitFor();
  await page.locator('#chrome-language-trigger').click(); await page.getByRole('option', {name:'中文',exact:true}).click();
  await page.getByRole('alert').filter({ hasText: '登录信息不正确' }).waitFor();
  check(true, 'error messages change language with the interface');
  await page.locator('#chrome-language-trigger').click(); await page.getByRole('option', {name:'English',exact:true}).click();
  await page.getByLabel('Password', { exact: true }).fill('Ourdocs123!');
  await page.getByRole('button', { name: 'Sign in', exact: true }).click();
  await page.getByRole('heading', { name: 'Product & Design', exact: true }).waitFor();
  check(new URL(page.url()).pathname === '/spaces/product', 'login opens the main space');
  await capture(page, 'workspace-en');
  let documentRequests = 0;
  let spaceRequests = 0;
  const observeRequests = request => {
    if (request.resourceType() === 'document') documentRequests++;
    if (new URL(request.url()).pathname === '/api/spaces/product/documents') spaceRequests++;
  };
  page.on('request', observeRequests);
  await page.evaluate(() => {
    window.__ourdocsSpa = true;
    window.__ourdocsSidebar = document.querySelector('.sidebar');
  });
  const assertSpa = async description => {
    check(documentRequests === 0 && await page.evaluate(() => window.__ourdocsSpa === true), `${description}: no document navigation`);
    check(await page.evaluate(() => window.__ourdocsSidebar === document.querySelector('.sidebar')), `${description}: sidebar stays mounted`);
  };
  await page.getByRole('link', { name: 'Welcome to our shared space', exact: false }).last().click();
  await page.getByRole('heading', { name: 'Welcome to our shared space', exact: true }).waitFor();
  await assertSpa('opening a document');
  await page.getByRole('link', { name: 'Design principles: let the content lead', exact: true }).click();
  await page.getByRole('heading', { name: 'Design principles: let the content lead', exact: true }).waitFor();
  check(new URL(page.url()).pathname === '/documents/design-principles', 'document navigation updates URL');
  await page.goBack();
  await page.getByRole('heading', { name: 'Welcome to our shared space', exact: true }).waitFor();
  await page.goForward();
  await page.getByRole('heading', { name: 'Design principles: let the content lead', exact: true }).waitFor();
  await assertSpa('browser Back and Forward');
  await page.getByRole('link', { name: 'All documents', exact: true }).click();
  await page.getByRole('heading', { name: 'Product & Design', exact: true }).waitFor();
  check(await page.locator('.document-paper').count() === 0, 'workspace route clears the previous reader');

  let releaseSlowResponse;
  let markSlowStarted;
  let markSlowFinished;
  const slowStarted = new Promise(resolve => { markSlowStarted = resolve; });
  const slowFinished = new Promise(resolve => { markSlowFinished = resolve; });
  const slowGate = new Promise(resolve => { releaseSlowResponse = resolve; });
  await page.route('**/api/documents/welcome', async route => {
    const response = await route.fetch();
    markSlowStarted();
    await slowGate;
    await route.fulfill({ response });
    markSlowFinished();
  });
  await page.getByRole('link', { name: 'Welcome to our shared space', exact: false }).last().click();
  await slowStarted;
  await page.getByRole('status').waitFor();
  await assertSpa('loading another reader');
  await page.getByRole('link', { name: 'Design principles: let the content lead', exact: true }).click();
  await page.getByRole('heading', { name: 'Design principles: let the content lead', exact: true }).waitFor();
  releaseSlowResponse();
  await slowFinished;
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  check(await page.getByRole('heading', { name: 'Design principles: let the content lead', exact: true }).isVisible(), 'late response from disposed reader cannot overwrite current document');
  check(new URL(page.url()).pathname === '/documents/design-principles', 'late response preserves active route');
  await page.unroute('**/api/documents/welcome');
  await page.getByRole('link', { name: 'All documents', exact: true }).click();
  await page.getByRole('heading', { name: 'Product & Design', exact: true }).waitFor();
  await assertSpa('returning to workspace');
  check(spaceRequests === 0, 'document navigation reuses the workspace resource');
  page.off('request', observeRequests);
  await page.getByRole('link', { name: 'Welcome to our shared space', exact: false }).last().click();
  await page.getByRole('heading', { name: 'Welcome to our shared space', exact: true }).waitFor();
  check(await page.locator('[data-block-id]').count() === 6, 'reader renders all paragraph blocks');
  check(await page.locator('.blocks-surface').getAttribute('aria-readonly') === 'false', 'document editor is writable');
  await page.reload();
  await page.getByRole('heading', { name: 'Welcome to our shared space', exact: true }).waitFor();
  await capture(page, 'document-en');
  await page.locator('#chrome-language-trigger').click(); await page.getByRole('option', {name:'中文',exact:true}).click();
  await page.waitForFunction(() => document.querySelector('[data-save-status]')?.dataset.tooltip === '修改会自动保存，并实时同步到此文档的其他已打开副本。');
  await capture(page, 'document-zh');
  await page.locator('#chrome-language-trigger').click(); await page.getByRole('option', {name:'English',exact:true}).click();
  await page.setViewportSize({ width: 390, height: 844 });
  await capture(page, 'document-mobile');
  await page.getByRole('link', { name: 'Product & Design', exact: true }).click();
  await page.getByRole('heading', { name: 'Product & Design', exact: true }).waitFor();
  await capture(page, 'workspace-mobile');
  await page.goto(`${baseURL}/documents/architecture`);
  await page.getByRole('heading', { name: 'Unable to open this page' }).waitFor();
  check(!await page.getByText('System boundaries, the data model').count(), 'forbidden document body is absent from UI');
  await capture(page, 'access-denied');
  await page.getByRole('link', { name: 'Back to my workspace' }).click();
  await page.getByRole('heading', { name: 'Product & Design', exact: true }).waitFor();
  await page.evaluate(() => { window.__ourdocsLogout = true; });
  await page.locator('#account-menu-trigger').click();await page.getByRole('menuitem',{name:'Sign out',exact:true}).click();
  await page.getByRole('heading', { name: 'Welcome to ourdocs' }).waitFor();
  check(await page.evaluate(() => window.__ourdocsLogout === true), 'sign out does not reload the application');
  check(new URL(page.url()).pathname === '/login', 'sign out updates the route');
  check(await page.getByLabel('Username or email', { exact: true }).inputValue() === '' && await page.getByLabel('Password', { exact: true }).inputValue() === '', 'login component is recreated without old credentials after logout');
  await page.goBack();
  await page.getByRole('heading', { name: 'Welcome to ourdocs' }).waitFor();
  check(await page.locator('[data-block-id]').count() === 0, 'browser Back after logout does not restore protected content');
  await capture(page, 'login-mobile');
  await page.goto(`${baseURL}/documents/welcome`);
  await page.getByRole('heading', { name: 'Welcome to ourdocs' }).waitFor();
  await page.getByLabel('Username or email', { exact: true }).fill('alice');
  await page.getByLabel('Password', { exact: true }).fill('Ourdocs123!');
  await page.getByRole('button', { name: 'Sign in', exact: true }).click();
  await page.getByRole('heading', { name: 'Welcome to our shared space', exact: true }).waitFor();
  check(new URL(page.url()).pathname === '/documents/welcome', 'deep link is retained through login');

  const bobContext = await browser.newContext({ viewport: { width: 1280, height: 900 } });
  const bob = await bobContext.newPage();
  bob.on('pageerror', error => errors.push(error.message));
  await login(bob, 'bob');
  await bob.getByRole('link', { name: 'Architecture and local development', exact: false }).last().click();
  await bob.getByRole('heading', { name: 'Architecture and local development', exact: true }).waitFor();
  await bob.goto(`${baseURL}/documents/welcome`);
  await bob.getByRole('heading', { name: 'Unable to open this page' }).waitFor();
  check(true, 'second user opens own space and cannot open another space document');
  await bobContext.close();
  await context.close();
  check(errors.length === 0, `browser has no uncaught errors: ${errors.join(', ')}`);
  console.log(`Browser and API acceptance checks passed (${assertions} assertions). Screenshots: ${output}`);
} catch (error) {
  console.error('Browser errors: '+JSON.stringify(errors));
  for(const [index,context]of browser.contexts().entries())for(const [tab,page]of context.pages().entries()){
    console.error('Page '+page.url()+': '+await page.locator('body').innerText().catch(()=>'<unavailable>'));
    await page.screenshot({path:resolve(output,'failure-'+index+'-'+tab+'.png'),fullPage:true,animations:'disabled'}).catch(()=>{});
  }
  throw error;
} finally {
  await api.dispose();
  await browser.close();
}
