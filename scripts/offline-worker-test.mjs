import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { createHash, webcrypto } from 'node:crypto';
import { runInNewContext } from 'node:vm';

const source = await readFile(new URL('../frontend/public/offline-worker.js', import.meta.url), 'utf8');
const origin = 'https://ourdocs.test';
const build = value => createHash('sha256').update(value).digest('hex');
function fixture({ maxUndrained = Infinity } = {}) {
  const stores = new Map();
  const server = new Map([
    ['/index.html', 'html-A'], ['/app.js', 'app-A'], ['/styles.css', 'css-A'],
    ['/editor.css', 'editor-A'], ['/favicon.svg', 'icon-A'],
  ]);
  const syntax = {'/syntax/v1/worker.js':'worker-A','/syntax/v1/runtime.mjs':'runtime-A','/syntax/v1/moonbit.wasm':'grammar-A'};
  server.set('/syntax/v1/manifest.json',JSON.stringify(Object.fromEntries(Object.entries(syntax).map(([path,value]) => [path,build(value)]))));
  for (const [path,value] of Object.entries(syntax)) server.set(path,value);
  let offline = false, failure = '';
  let undrained = 0;
  const pending = [];
  const key = request => new URL(typeof request === 'string' ? request : request.url, origin).pathname;
  const fetch = async request => {
    const path = key(request);
    if (offline || path === failure) throw new Error('network failure');
    if (undrained >= maxUndrained) await new Promise(resolve => pending.push(resolve));
    undrained++;
    const response = new Response(server.get(path) ?? 'not found', { status: server.has(path) ? 200 : 404 });
    const arrayBuffer = response.arrayBuffer.bind(response);
    response.arrayBuffer = async () => {
      const body = await arrayBuffer();
      undrained--;
      pending.shift()?.();
      return body;
    };
    return response;
  };
  const caches = { open: async name => {
    if (!stores.has(name)) stores.set(name, new Map());
    const store = stores.get(name);
    return {
      match: async request => store.get(key(request))?.clone(),
      put: async (request, response) => store.set(key(request), response.clone()),
      addAll: async requests => {
        const responses = await Promise.all(requests.map(fetch));
        if (responses.some(response => !response.ok)) throw new Error('bad response');
        requests.forEach((request, index) => store.set(key(request), responses[index]));
      },
    };
  }};
  function worker(digest) {
    const handlers = new Map();
    const self = { location: new URL('/offline-worker.js?build=' + digest, origin),
      clients: { claim: async () => {} }, addEventListener: (name, fn) => handlers.set(name, fn) };
    class WorkerRequest extends Request { constructor(path, options) { super(new URL(path, origin), options); } }
    runInNewContext(source, { self, caches, fetch, crypto: webcrypto, URL, Request: WorkerRequest, Response });
    const event = async (name, values = {}) => {
      const work = []; let response;
      handlers.get(name)?.({ ...values, waitUntil: promise => work.push(promise), respondWith: promise => { response = promise; } });
      const result = response ? await response : undefined;
      await Promise.all(work);
      return result;
    };
    return { install: () => event('install'), fetch: path => event('fetch', {request:{url:origin + path, method:'GET', mode:path.startsWith('/documents/') ? 'navigate' : 'cors'}}) };
  }
  return { worker, server, stores, build: (count = 6) => [...server.values()].slice(0, count).map(build).join(''), setOffline: value => { offline = value; }, fail: path => { failure = path; } };
}
test('installation drains response bodies before the browser fetch limit is exhausted', { timeout: 3000 }, async () => {
  for (const count of [5, 6]) {
    const app = fixture({ maxUndrained: 3 });
    const worker = app.worker(app.build(count));
    await worker.install();
    app.setOffline(true);
    assert.equal(await (await worker.fetch('/syntax/v1/moonbit.wasm')).text(), 'grammar-A');
  }
});
test('a pre-code-block client can install the complete current shell', async () => {
  const app = fixture(), legacy = app.worker(app.build(5));
  await legacy.install();
  app.setOffline(true);
  assert.equal(await (await legacy.fetch('/documents/welcome')).text(), 'html-A');
  assert.equal(await (await legacy.fetch('/app.js')).text(), 'app-A');
  assert.equal(await (await legacy.fetch('/syntax/v1/moonbit.wasm')).text(), 'grammar-A');
});
test('a legacy registration still rejects changed shell and invalid syntax assets', async () => {
  const app = fixture(), digest = app.build(5);
  app.server.set('/app.js', 'app-B');
  await assert.rejects(app.worker(digest).install(), /Application changed during installation/);
  app.server.set('/app.js', 'app-A');
  app.server.set('/syntax/v1/moonbit.wasm', 'unverified grammar');
  await assert.rejects(app.worker(digest).install(), /Incomplete syntax assets/);
  assert.equal(app.stores.size, 0, 'verification finishes before any shell cache is opened');
});
test('a compatibility install cannot overwrite an active version-one cache', async () => {
  const app = fixture(), digest = app.build(5);
  const preceding = new Map([['/app.js', new Response('old active app')]]);
  app.stores.set('ourdocs-shell-v1-' + digest, preceding);
  const next = app.worker(digest);
  await next.install();
  assert.equal(await preceding.get('/app.js').clone().text(), 'old active app');
  assert.equal(await (await next.fetch('/app.js')).text(), 'app-A');
});
test('an installed compatibility cohort stays immutable on a same-identity reinstall', async () => {
  const app = fixture(), digest = app.build(5), active = app.worker(digest);
  await active.install();
  app.server.set('/syntax/v1/moonbit.wasm', 'grammar-B');
  const manifest = JSON.parse(app.server.get('/syntax/v1/manifest.json'));
  manifest['/syntax/v1/moonbit.wasm'] = build('grammar-B');
  app.server.set('/syntax/v1/manifest.json', JSON.stringify(manifest));
  await assert.rejects(app.worker(digest).install(), /Application changed under an installed build/);
  app.setOffline(true);
  assert.equal(await (await app.worker(digest).fetch('/syntax/v1/moonbit.wasm')).text(), 'grammar-A');
  assert.equal(await (await active.fetch('/app.js')).text(), 'app-A');
});
test('malformed, truncated and unsupported registration digests fail closed', async () => {
  const app = fixture();
  for (const digest of ['', 'z'.repeat(320), app.build(5).slice(0, -1), app.build(4), app.build() + build('unknown file')]) {
    await assert.rejects(app.worker(digest).install(), /Missing application build/);
  }
  assert.equal(app.stores.size, 0);
});
test('an active shell stays on one complete application build during deployment', async () => {
  const app = fixture(), a = app.worker(app.build());
  await a.install();
  app.server.set('/app.js', 'app-B'); app.server.set('/index.html', 'html-B'); app.server.set('/styles.css', 'css-B');
  assert.equal(await (await a.fetch('/app.js')).text(), 'app-A');
  app.setOffline(true);
  assert.equal(await (await a.fetch('/documents/welcome')).text(), 'html-A');
  assert.equal(await (await a.fetch('/styles.css')).text(), 'css-A');
  assert.equal(await (await a.fetch('/syntax/v1/moonbit.wasm')).text(),'grammar-A');
});
test('a failed next-build install leaves the active offline build intact', async () => {
  const app = fixture(), a = app.worker(app.build());
  await a.install();
  app.server.set('/app.js', 'app-B'); app.server.set('/index.html', 'html-B'); app.fail('/styles.css');
  await assert.rejects(app.worker(app.build()).install());
  app.setOffline(true);
  assert.equal(await (await a.fetch('/app.js')).text(), 'app-A');
  assert.equal(await (await a.fetch('/documents/welcome')).text(), 'html-A');
});
test('a new worker verifies its build and never handles private API data', async () => {
  const app = fixture();
  await assert.rejects(app.worker(build('different-app')).install());
  const a = app.worker(app.build());
  await a.install();
  assert.equal(await a.fetch('/api/documents/welcome'), undefined);
  assert.equal(await a.fetch('/api/me'), undefined);
  assert.equal(await a.fetch('/app.js?__ourdocs_shell=1'), undefined);
});
test('syntax hashes prevent a mixed or incomplete worker cohort from installing', async () => {
  const app = fixture(), first = app.worker(app.build());
  await first.install();
  app.server.set('/syntax/v1/moonbit.wasm', 'unreviewed grammar');
  await assert.rejects(app.worker(app.build()).install(), /Incomplete syntax assets/);
  app.setOffline(true);
  assert.equal(await (await first.fetch('/syntax/v1/moonbit.wasm')).text(),'grammar-A');
});
