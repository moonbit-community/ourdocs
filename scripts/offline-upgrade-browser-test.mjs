import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { createServer } from 'node:http';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { once } from 'node:events';
import { setTimeout as delay } from 'node:timers/promises';
import { chromium } from 'playwright';

const originFiles = ['/index.html', '/app.js', '/styles.css', '/editor.css', '/favicon.svg'];
const hash = value => createHash('sha256').update(value).digest('hex');
const browserSource = await readFile(new URL('../frontend/main/browser.mbt', import.meta.url), 'utf8');
const currentRegistration = browserSource.slice(browserSource.indexOf('extern "js" fn prepare_offline_shell()'))
  .split('\n').filter(line => line.includes('#|')).map(line => line.slice(line.indexOf('#|') + 2)).join('\n');
// Freeze the preceding five-file contract while executing the real bootstrap.
const legacyRegistration = currentRegistration.replace(/const files = \[[^;]+;/, 'const files = ' + JSON.stringify(originFiles) + ';');
const previousWorker = await readFile(new URL('./fixtures/offline-worker-v1.js', import.meta.url), 'utf8');
const currentWorker = await readFile(new URL('../frontend/public/offline-worker.js', import.meta.url), 'utf8');
function cohort(name, registration) {
  const resources = new Map([
    ['/index.html', '<!doctype html><html><head><title>Shell upgrade acceptance</title><script src="/app.js" defer></script></head><body><p data-shell>' + name + '</p></body></html>'],
    ['/app.js', '(' + registration + ')();'],
    ['/styles.css', 'body { color: #1f2329; }'],
    ['/editor.css', 'p { margin: 0; }'],
    ['/favicon.svg', '<svg xmlns="http://www.w3.org/2000/svg"/>'],
    ['/syntax/v1/worker.js', '/* ' + name + ' syntax worker */'],
    ['/syntax/v1/runtime.mjs', '/* ' + name + ' runtime */'],
    ['/syntax/v1/moonbit.wasm', name + ' verified grammar'],
  ]);
  resources.set('/syntax/v1/manifest.json', JSON.stringify(Object.fromEntries(
    [...resources].filter(([path]) => path.startsWith('/syntax/')).map(([path, value]) => [path, hash(value)]),
  )));
  return resources;
}
const preceding = cohort('preceding', legacyRegistration), current = cohort('current', currentRegistration);
let deployed = preceding;
const requests = [];
const server = createServer((request, response) => {
  const path = new URL(request.url, 'http://localhost').pathname;
  requests.push(path);
  if (requests.length > 100) requests.shift();
  if (path === '/favicon.ico') { response.writeHead(204).end(); return; }
  let content = path === '/offline-worker.js' ? (deployed === preceding ? previousWorker : currentWorker) : deployed.get(path);
  if (path === '/' || path.startsWith('/documents/')) content = deployed.get('/index.html');
  const type = path.endsWith('.js') || path.endsWith('.mjs') ? 'text/javascript'
    : path.endsWith('.json') ? 'application/json' : path.endsWith('.css') ? 'text/css' : 'text/html';
  response.writeHead(content === undefined ? 404 : 200, { 'Content-Type': type, 'Cache-Control': 'no-store' }).end(content ?? 'not found');
});
server.listen(0, '127.0.0.1');
await once(server, 'listening');
const base = 'http://127.0.0.1:' + server.address().port;
const output = new URL('../.preview/offline-upgrade/', import.meta.url);
await mkdir(output, { recursive: true });
let browser;
let context;
const errors = [];
let assertions = 0;
const check = (value, message) => { assert.ok(value, message); assertions++; };
async function draft(page, create = false) {
  return page.evaluate(create => new Promise((resolve, reject) => {
    const open = indexedDB.open('ourdocs-local-v1', 1);
    open.onupgradeneeded = () => open.result.createObjectStore('records');
    open.onerror = () => reject(open.error);
    open.onsuccess = () => {
      const db = open.result, tx = db.transaction('records', create ? 'readwrite' : 'readonly');
      const records = tx.objectStore('records');
      if (create) records.put('unsynced local draft', 'body:alice:upgrade:writer');
      const get = records.get('body:alice:upgrade:writer');
      tx.oncomplete = () => { db.close(); resolve(get.result); };
      tx.onerror = () => reject(tx.error);
    };
  }), create);
}
async function waiting(page, digest) {
  for (let attempt = 0; attempt < 200; attempt++) {
    const url = await page.evaluate(async digest => {
      const worker = (await navigator.serviceWorker.getRegistration('/'))?.waiting;
      return worker?.state === 'installed' && new URL(worker.scriptURL).searchParams.get('build') === digest ? worker.scriptURL : null;
    }, digest);
    if (url) return url;
    await delay(50);
  }
  throw new Error('The next application build did not reach the waiting state');
}
async function activated(context, url) {
  const worker = context.serviceWorkers().find(worker => worker.url() === url);
  assert.ok(worker, 'the installed worker is visible to the browser context');
  for (let attempt = 0; attempt < 100; attempt++) {
    if (await worker.evaluate(() => self.registration.active?.scriptURL === self.location.href && self.registration.active?.state === 'activated')) return;
    await delay(50);
  }
  throw new Error('The waiting worker did not activate after its last old client closed');
}
try {
  browser = await chromium.launch({ headless: true, ...(process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}) });
  context = await browser.newContext();
  context.on('page', page => page.on('pageerror', error => errors.push(error.message)));
  context.on('requestfailed', request => errors.push(request.url() + ': ' + request.failure()?.errorText));
  context.on('console', message => { if (message.type() === 'error') errors.push(message.text()); });
  await context.addInitScript(() => {
    if (!('serviceWorker' in navigator)) return;
    const register = navigator.serviceWorker.register.bind(navigator.serviceWorker);
    navigator.serviceWorker.register = (...args) => register(...args).then(registration => {
      window.__registeredURL = args[0];
      return registration;
    }).catch(error => {
      window.__registrationError = error.message;
      throw error;
    });
  });
  let page = await context.newPage();
  await page.goto(base + '/documents/welcome');
  await page.waitForFunction(() => navigator.serviceWorker.controller, null, { timeout: 10000 });
  check(await draft(page, true) === 'unsynced local draft', 'the old profile has a durable unsynced draft');
  const peer = await context.newPage();
  await peer.goto(base + '/documents/welcome');
  await peer.waitForFunction(() => navigator.serviceWorker.controller);
  await peer.waitForFunction(() => window.__registeredURL);
  deployed = current;
  await page.reload();
  const legacyUpgrade = await waiting(page, originFiles.map(path => hash(current.get(path))).join(''));
  check(await page.locator('[data-shell]').textContent() === 'preceding', 'reload keeps the active editor on its complete preceding shell');
  check(await page.evaluate(async () => (await fetch('/app.js')).text()) === preceding.get('/app.js'), 'the waiting upgrade does not change scripts under an open editor');
  await page.close();
  const peerWaiting = await peer.evaluate(async () => (await navigator.serviceWorker.getRegistration('/')).waiting?.scriptURL);
  assert.equal(peerWaiting, legacyUpgrade, 'a second old tab keeps the upgrade waiting');
  assertions++;
  await peer.close();
  await activated(context, legacyUpgrade);
  page = await context.newPage();
  await page.goto(base + '/documents/welcome');
  check(await page.locator('[data-shell]').textContent() === 'current', 'closing old clients upgrades the profile without clearing storage');
  check(await draft(page) === 'unsynced local draft', 'legacy-to-current activation preserves IndexedDB drafts');
  const currentUpgrade = await waiting(page, [...originFiles, '/syntax/v1/manifest.json'].map(path => hash(current.get(path))).join(''));
  await context.setOffline(true);
  await page.reload();
  check(await page.locator('[data-shell]').textContent() === 'current', 'the compatibility installation reopens offline');
  check(await page.evaluate(async () => (await fetch('/syntax/v1/moonbit.wasm')).text()) === current.get('/syntax/v1/moonbit.wasm'), 'legacy registration cached the complete verified syntax cohort');
  await page.close();
  await activated(context, currentUpgrade);
  await context.setOffline(false);
  page = await context.newPage();
  await page.goto(base + '/documents/welcome');
  await page.waitForFunction(() => new URL(navigator.serviceWorker.controller?.scriptURL || location.href).searchParams.get('build')?.length === 384);
  check(await draft(page) === 'unsynced local draft', 'the following current-format registration preserves the same draft');
  const caches = await page.evaluate(() => window.caches.keys());
  check(caches.some(name => name.startsWith('ourdocs-shell-v1-')) && caches.some(name => name.startsWith('ourdocs-shell-v2-')), 'the migration never overwrites or deletes preceding caches');
  await writeFile(new URL('result.json', output), JSON.stringify({ assertions, legacyDigestLength: 320, currentDigestLength: 384 }, null, 2));
  console.log('Offline shell upgrade acceptance passed (' + assertions + ' assertions).');
} catch (error) {
  for (const page of context?.pages() ?? []) {
    console.error('Upgrade diagnostic', await page.evaluate(async () => {
      const registration = await navigator.serviceWorker.getRegistration('/');
      return { secure: isSecureContext, script: document.scripts[0]?.src, registrationError: window.__registrationError, installing: registration?.installing?.state, active: registration?.active?.scriptURL,
        waiting: registration?.waiting?.scriptURL, controller: navigator.serviceWorker.controller?.scriptURL };
    }).catch(() => null));
  }
  console.error('Upgrade requests and page errors', requests, errors);
  throw error;
} finally {
  await browser?.close();
  await new Promise(resolve => server.close(resolve));
}
