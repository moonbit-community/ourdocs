import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { createServer } from 'node:http';
import { mkdir, mkdtemp, readFile, writeFile } from 'node:fs/promises';
import { once } from 'node:events';
import { join, resolve } from 'node:path';
import { chromium } from 'playwright';
import { shellAssets } from './shell-assets.mjs';
import { closeBrowser, closeHttpServer } from './browser-test-cleanup.mjs';

const root = resolve(import.meta.dirname, '..');
const output = resolve(root, '.preview/offline-upgrade');
await mkdir(output, { recursive: true });
const hash = value => createHash('sha256').update(value).digest('hex');
const browserSource = await readFile(join(root, 'frontend/main/browser.mbt'), 'utf8');
const registration = browserSource.slice(browserSource.indexOf('extern "js" fn prepare_offline_shell()'))
  .split('\n').filter(line => line.includes('#|')).map(line => line.slice(line.indexOf('#|') + 2)).join('\n');
const currentWorker = await readFile(join(root, 'frontend/public/offline-worker.js'), 'utf8');
const precedingWorker = await readFile(join(root, 'scripts/fixtures/offline-worker-v2.js'), 'utf8');
const legacy = new Map([
  ['/index.html', '<!doctype html><title>Upgrade</title><script src="/app.js" defer></script><p data-shell>legacy</p>'],
  ['/app.js', '(' + registration + ')();'], ['/styles.css', '/* legacy css */'],
  ['/editor.css', '/* legacy editor */'], ['/favicon.svg', '<svg/>'],
  ['/syntax/v1/worker.js', 'self.onmessage=async()=>postMessage(await(await fetch("/syntax/v1/moonbit.wasm")).text());'], ['/syntax/v1/runtime.mjs', '/* legacy runtime */'],
  ['/syntax/v1/moonbit.wasm', 'legacy grammar'],
]);
legacy.set('/syntax/v1/manifest.json', JSON.stringify(Object.fromEntries(
  [...legacy].filter(([path]) => path.startsWith('/syntax/')).map(([path, value]) => [path, hash(value)]),
)));
const known = new Map();
const optionalPath = '/syntax/languages/ocaml.wasm';
async function cohort(name, { pierre = false } = {}) {
  const dir = await mkdtemp(join(output, 'cohort-'));
  const resources = new Map([
    ['/index.html', '<!doctype html><html><head><title>Upgrade</title><link rel="stylesheet" href="/styles.css"><script src="/app.js" defer></script></head><body><p data-shell>' + name + '</p></body></html>'],
    ['/app.js', '(' + registration + ')();'], ['/styles.css', '/* ' + name + ' css */'],
    ['/editor.css', '/* ' + name + ' editor */'], ['/favicon.svg', '<svg/>'],
    ['/syntax/v1/worker.js', 'self.onmessage=()=>postMessage("' + name + ' worker");'],
  ]);
  if (pierre) {
    resources.set('/syntax/v1/pierre.mjs', '/* ' + name + ' Pierre bundle */');
  } else {
    resources.set('/syntax/v1/runtime.mjs', '/* ' + name + ' runtime */');
    resources.set('/syntax/v1/moonbit.wasm', name + ' grammar');
  }
  resources.set('/syntax/v1/manifest.json', JSON.stringify(Object.fromEntries([...resources].filter(([path]) => path.startsWith('/syntax/')).map(([path, value]) => [path, hash(value)]))));
  if (!pierre) {
    resources.set(optionalPath, name + ' OCaml grammar');
    resources.set('/syntax/languages/manifest.json', JSON.stringify({ [optionalPath]: hash(resources.get(optionalPath)) }));
  }
  for (const [path, value] of resources) { await mkdir(resolve(dir, '.' + path, '..'), { recursive: true }); await writeFile(join(dir, path), value); }
  const manifest = await shellAssets(dir);
  for (const path of [...Object.keys(manifest.files), ...Object.keys(manifest.lazySyntax ?? {})]) {
    known.set('/shell/' + manifest.build + path, await readFile(join(dir, 'shell', manifest.build, path)));
  }
  known.set('/shell/' + manifest.build + '/shell.json', JSON.stringify(manifest));
  resources.set('/index.html', await readFile(join(dir, 'index.html')));
  resources.set('/shell.json', JSON.stringify(manifest));
  return { resources, manifest };
}
const a = await cohort('release-A'), b = await cohort('release-B'), c = await cohort('release-C');
const d = await cohort('release-D', { pierre: true });
let deployed = null, broken = '';
const server = createServer((request, response) => {
  const url = new URL(request.url, 'http://localhost'), path = url.pathname;
  const resources = deployed ? deployed.resources : legacy;
  let content = path === '/offline-worker.js' ? deployed ? currentWorker : precedingWorker
    : known.get(path) ?? resources.get(path);
  if (path === '/' || path.startsWith('/documents/')) content = resources.get('/index.html');
  if (path === broken) content = undefined;
  const type = path.endsWith('.js') || path.endsWith('.mjs') ? 'text/javascript' : path.endsWith('.json') ? 'application/json' : path.endsWith('.css') ? 'text/css' : 'text/html';
  response.writeHead(content === undefined ? 404 : 200, { 'Content-Type': type, 'Cache-Control': 'no-store' }).end(content ?? 'not found');
});
server.listen(0, '127.0.0.1'); await once(server, 'listening');
const base = 'http://127.0.0.1:' + server.address().port;
const browser = await chromium.launch({ headless: true });
const context = await browser.newContext();
await context.addInitScript(() => {
  if (!navigator.serviceWorker) return;
  const register = navigator.serviceWorker.register.bind(navigator.serviceWorker);
  window.__registrations = [];
  navigator.serviceWorker.register = (...args) => register(...args).then(value => {
    window.__registrations.push({url:args[0],state:value.installing?.state});
    value.installing?.addEventListener('statechange', () => window.__registrations.push({url:args[0],state:value.installing?.state,waiting:value.waiting?.state}));
    return value;
  }).catch(error => { window.__registrations.push({url:args[0],error:error.message});throw error; });
});
const errors = [], logs = []; context.on('page', page => page.on('pageerror', error => errors.push(error.message)));
context.on('console', message => logs.push(message.type() + ': ' + message.text()));
let assertions = 0;
const check = (value, message) => { assert.ok(value, message); assertions++; };
async function controlled(page, format) {
  await page.waitForFunction(format => {
    const url = navigator.serviceWorker.controller?.scriptURL;
    return url && (format === 'legacy' ? new URL(url).searchParams.has('build') : new URL(url).searchParams.has('release'));
  }, format, { timeout: 20000 });
}
async function draft(page, write = false) {
  return page.evaluate(write => new Promise((resolve, reject) => {
    const open = indexedDB.open('ourdocs-local-v1', 1);
    open.onupgradeneeded = () => open.result.createObjectStore('records');
    open.onerror = () => reject(open.error);
    open.onsuccess = () => {
      const db = open.result, tx = db.transaction('records', write ? 'readwrite' : 'readonly'), records = tx.objectStore('records');
      if (write) records.put('unsynced draft retained', 'body:alice:upgrade:writer');
      const get = records.get('body:alice:upgrade:writer'); tx.oncomplete = () => { db.close(); resolve(get.result); };
    };
  }), write);
}
async function wake(page) {
  await page.evaluate(() => dispatchEvent(new Event('online')));
}
try {
  const old = await context.newPage(); await old.goto(base + '/documents/old'); await controlled(old, 'legacy');
  const previousURL = await old.evaluate(() => navigator.serviceWorker.controller.scriptURL);
  const peer = await context.newPage(); await peer.goto(base + '/documents/peer'); await controlled(peer, 'legacy');
  check(await draft(old, true) === 'unsynced draft retained', 'legacy profile contains a durable draft');
  deployed = a;
  // A reload causes the old worker's update to install the new compatible bridge.
  await old.reload();
  await old.waitForFunction(url => navigator.serviceWorker.controller?.scriptURL !== url, previousURL, { timeout: 20000 });
  await old.reload();
  await old.waitForFunction(() => document.querySelector('meta[name="ourdocs-build"]'), null, { timeout: 20000 });
  await controlled(old, 'modern');
  check(await old.locator('[data-shell]').textContent() === 'release-A', 'legacy profile refreshes into the current version while another old tab stays open');
  check(await peer.locator('[data-shell]').textContent() === 'legacy', 'peer old page is not reloaded');
  check(await peer.evaluate(async () => (await fetch('/app.js')).text()) === legacy.get('/app.js'), 'old peer scripts stay bound to its preceding cache after controller replacement');
  check(await peer.evaluate(async () => (await fetch('/syntax/v1/moonbit.wasm')).text()) === legacy.get('/syntax/v1/moonbit.wasm'), 'old peer lazy syntax remains on the legacy cohort');
  check(await peer.evaluate(() => new Promise((resolve, reject) => {
    const worker = new Worker('/syntax/v1/worker.js');
    worker.onmessage = event => { worker.terminate(); resolve(event.data); };
    worker.onerror = reject; worker.postMessage('load');
  })) === 'legacy grammar', 'a real old-page syntax worker inherits the legacy resource version');
  check(await draft(old) === 'unsynced draft retained', 'legacy migration retains IndexedDB drafts');
  const held = await context.newPage(); await held.goto(base + '/documents/held'); await controlled(held, 'modern');
  deployed = b;
  const optionalUrl = '/shell/' + b.manifest.build + optionalPath;
  broken = optionalUrl;
  await wake(old);
  await old.waitForFunction(() => !!window[Symbol.for('ourdocs.shell-update')]?.ready, null, { timeout: 20000 });
  check(await held.locator('[data-shell]').textContent() === 'release-A', 'an open page keeps its original build when a new worker activates');
  check(await held.evaluate(async build => (await fetch('/shell/' + build + '/styles.css')).text(), a.manifest.build) === '/* release-A css */', 'old page versioned styles remain readable');
  check(await held.evaluate(id => new Promise((resolve, reject) => {
    const worker = new Worker('/shell/' + id + '/syntax/v1/worker.js');
    worker.onmessage = event => { worker.terminate(); resolve(event.data); };
    worker.onerror = reject; worker.postMessage('load');
  }), a.manifest.build) === 'release-A worker', 'a new lazy worker in an old page stays on the page build');
  await old.reload();
  check(await old.locator('[data-shell]').textContent() === 'release-B', 'ordinary refresh loads the newer shell while an optional grammar is unavailable');
  const optionalFetch = (page, build) => page.evaluate(async ({ url, integrity }) => {
    const response = await fetch(url, { integrity });
    return response.text();
  }, { url: optionalUrl, integrity: 'sha256-' + Buffer.from(build.lazySyntax[optionalPath], 'hex').toString('base64') });
  await assert.rejects(optionalFetch(old, b.manifest));
  broken = '';
  check(await optionalFetch(old, b.manifest) === 'release-B OCaml grammar', 'a verified optional grammar loads on first use');
  await held.reload();
  check(await held.locator('[data-shell]').textContent() === 'release-B', 'the second page independently refreshes to the new version');
  await old.evaluate(async id => {
    const cache = await caches.open('ourdocs-shell-v3-' + id);
    await cache.delete('/shell/' + id + '/app.js');
  }, b.manifest.build);
  await old.reload();
  check(await old.locator('[data-shell]').textContent() === 'release-B', 'online refresh repairs a missing script before returning version B HTML');
  await context.setOffline(true); await old.reload();
  check(await old.locator('[data-shell]').textContent() === 'release-B', 'offline refresh reopens the most recent complete cohort');
  check(await old.evaluate(async build => (await fetch('/shell/' + build + '/syntax/v1/moonbit.wasm')).text(), b.manifest.build) === 'release-B grammar', 'offline syntax matches the active shell');
  check(await optionalFetch(old, b.manifest) === 'release-B OCaml grammar', 'the previously loaded optional grammar is available offline');
  check(await draft(old) === 'unsynced draft retained', 'offline refresh preserves draft storage');
  await old.evaluate(async id => {
    const cache = await caches.open('ourdocs-shell-v3-' + id);
    await cache.delete('/shell/' + id + '/app.js');
  }, b.manifest.build);
  await old.reload();
  check(await old.locator('[data-shell]').textContent() === 'release-A', 'offline refresh falls back to another complete version when the latest script was evicted');
  await context.setOffline(false); await old.reload();
  check(await old.locator('[data-shell]').textContent() === 'release-B', 'returning online repairs the latest version without deleting local data');
  deployed = c; broken = '/shell/' + c.manifest.build + '/app.js';
  await old.reload();
  check(await old.locator('[data-shell]').textContent() === 'release-B', 'a broken deployment keeps the previous complete shell');
  check(!await old.evaluate(() => window[Symbol.for('ourdocs.shell-update')]?.ready), 'an incomplete release is not offered as ready');
  await old.waitForFunction(() => !!window[Symbol.for('ourdocs.shell-update')]?.failed, null, { timeout: 25000 });
  broken = '';
  await old.reload();
  check(await old.locator('[data-shell]').textContent() === 'release-B', 'normal refresh does not retry the failed build');
  deployed = d;
  await wake(old);
  await old.waitForFunction(() => !!window[Symbol.for('ourdocs.shell-update')]?.ready, null, { timeout: 20000 });
  await old.reload();
  check(await old.locator('[data-shell]').textContent() === 'release-D', 'a Pierre-only deployment upgrades from the older syntax assets');
  check(await held.locator('[data-shell]').textContent() === 'release-B', 'the open page keeps its older syntax build');
  check(await optionalFetch(held, b.manifest) === 'release-B OCaml grammar', 'the open page can still read its older optional grammar');
  await context.setOffline(true);
  await old.reload();
  check(await old.locator('[data-shell]').textContent() === 'release-D', 'the Pierre-only build loads offline');
  const bundle = await old.evaluate(async id => (await fetch('/shell/' + id + '/syntax/v1/pierre.mjs')).text(), d.manifest.build);
  check(bundle === '/* release-D Pierre bundle */', 'the Pierre bundle is cached with the new build');
  check(await draft(old) === 'unsynced draft retained', 'the Pierre-only upgrade retains the original draft');
  check(errors.length === 0, 'no uncaught page errors: ' + errors.join(', '));
  await writeFile(join(output, 'result.json'), JSON.stringify({ assertions, errors }, null, 2));
  console.log('Offline shell upgrade acceptance passed (' + assertions + ' assertions).');
} catch (error) {
  console.error('Browser logs', logs);
  for (const page of context.pages()) console.error('Upgrade diagnostic', await page.evaluate(async () => ({
    text: document.body.innerText, build: document.querySelector('meta[name="ourdocs-build"]')?.content,
    update: window[Symbol.for('ourdocs.shell-update')], controller: navigator.serviceWorker.controller?.scriptURL, attempts:window.__registrations,
    registrations: (await navigator.serviceWorker.getRegistrations()).map(r => ({ active: r.active?.scriptURL, waiting: r.waiting?.scriptURL, installing: r.installing?.state })),
  })).catch(() => null));
  throw error;
} finally {
  console.log('Offline upgrade cleanup started');
  try { await closeBrowser(browser); }
  finally { await closeHttpServer(server); }
  console.log('Offline upgrade cleanup completed');
}
