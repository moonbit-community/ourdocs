import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { createHash, webcrypto } from 'node:crypto';
import { runInNewContext } from 'node:vm';

const source = await readFile(new URL('../frontend/public/offline-worker.js', import.meta.url), 'utf8');
const origin = 'https://ourdocs.test';
const build = value => createHash('sha256').update(value).digest('hex');
function fixture({ maxUndrained = Infinity } = {}) {
  const stores = new Map(), requests = [];
  const server = new Map([
    ['/index.html', 'html-A'], ['/app.js', 'app-A'], ['/styles.css', 'css-A'],
    ['/editor.css', 'editor-A'], ['/favicon.svg', 'icon-A'],
  ]);
  const syntax = {'/syntax/v1/worker.js':'worker-A','/syntax/v1/runtime.mjs':'runtime-A','/syntax/v1/moonbit.wasm':'grammar-A'};
  server.set('/syntax/v1/manifest.json',JSON.stringify(Object.fromEntries(Object.entries(syntax).map(([path,value]) => [path,build(value)]))));
  for (const [path,value] of Object.entries(syntax)) server.set(path,value);
  server.set('/katex/katex.min.js', 'katex runtime');
  server.set('/katex/katex.min.css', 'katex styles');
  server.set('/katex/fonts/KaTeX_Main-Regular.woff2', 'katex font');
  let offline = false, failure = '';
  let undrained = 0;
  const pending = [];
  const key = request => new URL(typeof request === 'string' ? request : request.url, origin).pathname;
  const fetch = async request => {
    const path = key(request);
    requests.push(path);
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
  const caches = { keys: async () => [...stores.keys()], open: async name => {
    if (!stores.has(name)) stores.set(name, new Map());
    const store = stores.get(name);
    return {
      match: async request => store.get(key(request))?.clone(),
      put: async (request, response) => store.set(key(request), response.clone()),
      delete: async request => store.delete(key(request)),
      addAll: async requests => {
        const responses = await Promise.all(requests.map(fetch));
        if (responses.some(response => !response.ok)) throw new Error('bad response');
        requests.forEach((request, index) => store.set(key(request), responses[index]));
      },
    };
  }};
  let previous = null, clients = [];
  function publish(name, lazySyntax = {}, lazyMermaid = {}) {
    const id = build(name), base = '/shell/' + id, files = {};
    const resources = new Map([...server].filter(([path]) => !path.startsWith('/shell/') && path !== '/shell.json'));
    resources.set('/index.html', '<html><head><meta name="ourdocs-build" content="' + id + '" /></head><body>' + name + '</body></html>');
    resources.set('/app.js', name + ' app');
    resources.set('/styles.css', name + ' styles');
    const syntax = {};
    for (const [path] of resources) if (/^\/syntax\/v1\/.*\.(js|mjs|wasm|scm)$/.test(path)) {
      resources.set(path, name + path); syntax[path] = build(name + path);
    }
    resources.set('/syntax/v1/manifest.json', JSON.stringify(syntax));
    for (const [path, text] of resources) { files[path] = build(text); server.set(base + path, text); }
    const manifest = { version: 3, build: id, files };
    for (const [group, assets] of Object.entries({ lazySyntax, lazyMermaid })) {
      for (const [path, text] of Object.entries(assets)) {
        (manifest[group] ??= {})[path] = build(text);
        server.set(base + path, text);
      }
    }
    server.set(base + '/shell.json', JSON.stringify(manifest));
    server.set('/shell.json', JSON.stringify(manifest));
    return manifest;
  }
  function worker(digest, modern = false) {
    const handlers = new Map();
    const self = { location: new URL('/offline-worker.js?' + (modern ? 'release=' : 'build=') + digest, origin),
      registration: { active: previous }, clients: { claim: async () => {}, matchAll: async () => clients },
      skipWaiting: async () => {}, addEventListener: (name, fn) => handlers.set(name, fn) };
    class WorkerRequest extends Request { constructor(path, options) { super(new URL(path, origin), options); } }
    runInNewContext(source, { self, caches, fetch, crypto: webcrypto, URL, Request: WorkerRequest, Response, AbortSignal });
    const event = async (name, values = {}) => {
      const work = []; let response;
      handlers.get(name)?.({ ...values, waitUntil: promise => work.push(promise), respondWith: promise => { response = promise; } });
      const result = response ? await response : undefined;
      await Promise.all(work);
      return result;
    };
    return { install: () => event('install'), fetch: (path, extra = {}) => event('fetch', {request:{url:origin + path, method:'GET', mode:path.startsWith('/documents/') ? 'navigate' : 'cors'}, ...extra}) };
  }
  return { worker, server, stores, publish, requests, oldClients: (digest, ids) => { previous={scriptURL:origin+'/offline-worker.js?build='+digest};clients=ids.map(id=>({id})); },
    build: (count = 6) => [...server.values()].slice(0, count).map(build).join(''), setOffline: value => { offline = value; }, fail: path => { failure = path; } };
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

test('online navigation gets a complete new shell while pinned resources remain old', async () => {
  const app = fixture(), a = app.publish('release-A'), active = app.worker(a.build, true);
  await active.install();
  const b = app.publish('release-B');
  assert.match(await (await active.fetch('/documents/one')).text(), /release-B/);
  assert.equal(await (await active.fetch('/shell/' + a.build + '/app.js')).text(), 'release-A app');
  assert.equal(await (await active.fetch('/shell/' + b.build + '/app.js')).text(), 'release-B app');
  app.setOffline(true);
  assert.match(await (await app.worker(b.build, true).fetch('/documents/one')).text(), /release-B/);
  assert.equal(await (await active.fetch('/shell/' + a.build + '/syntax/v1/moonbit.wasm')).text(), 'release-A/syntax/v1/moonbit.wasm');
});
test('failed next shell validation falls back without publishing incomplete resources', async () => {
  const app = fixture(), a = app.publish('stable'), active = app.worker(a.build, true);
  await active.install();
  const b = app.publish('broken');
  app.server.set('/shell/' + b.build + '/app.js', 'wrong bytes');
  assert.match(await (await active.fetch('/documents/one')).text(), /stable/);
  assert.equal((await active.fetch('/shell/' + b.build + '/app.js')).type, 'error');
  assert.equal(await (await active.fetch('/shell/' + a.build + '/app.js')).text(), 'stable app');
});
test('legacy clients and their syntax workers stay pinned across worker replacement and restart', async () => {
  const app = fixture(), old = app.build(), preceding = app.worker(old);
  await preceding.install(); app.oldClients(old, ['old-tab']);
  const b = app.publish('modern'), active = app.worker(b.build, true);
  await active.install();
  assert.equal(await (await active.fetch('/app.js', {clientId:'old-tab'})).text(), 'app-A');
  assert.equal(await (await active.fetch('/syntax/v1/worker.js', {clientId:'old-tab',resultingClientId:'syntax-worker'})).text(), 'worker-A');
  const restarted = app.worker(b.build, true);
  assert.equal(await (await restarted.fetch('/syntax/v1/moonbit.wasm', {clientId:'syntax-worker'})).text(), 'grammar-A');
  assert.equal(await (await restarted.fetch('/app.js', {clientId:'late-legacy-client'})).text(), 'app-A');
  assert.match(await (await restarted.fetch('/documents/new')).text(), /modern/);
});
test('a fixed release identity cannot change after completion', async () => {
  const app = fixture(), a = app.publish('fixed'), active = app.worker(a.build, true);
  await active.install();
  const altered = JSON.parse(app.server.get('/shell.json'));
  altered.files['/app.js'] = build('changed');
  app.server.set('/shell.json', JSON.stringify(altered));
  app.server.set('/shell/' + a.build + '/shell.json', JSON.stringify(altered));
  await assert.rejects(app.worker(a.build, true).install(), /Application changed under an installed build/);
  assert.equal(await (await active.fetch('/shell/' + a.build + '/app.js')).text(), 'fixed app');
});
test('release manifest cannot omit a declared syntax resource', async () => {
  const app = fixture(), a = app.publish('incomplete');
  delete a.files['/syntax/v1/moonbit.wasm'];
  app.server.set('/shell.json', JSON.stringify(a));
  app.server.set('/shell/' + a.build + '/shell.json', JSON.stringify(a));
  await assert.rejects(app.worker(a.build, true).install(), /Incomplete syntax manifest/);
  assert.equal(app.stores.get('ourdocs-shell-v3-' + a.build).has('/shell/' + a.build + '/.complete'), false);
});
test('release shell never handles private API or cross-origin requests', async () => {
  const app = fixture(), a = app.publish('api'), active = app.worker(a.build, true);
  await active.install();
  assert.equal(await active.fetch('/api/me'), undefined);
  assert.equal(await active.fetch('/api/documents/one'), undefined);
  assert.equal(await active.fetch('/shell.json?__ourdocs_shell=1'), undefined);
  assert.equal(await active.fetch('/app.js', {request:{url:'https://other.test/app.js',method:'GET'}}), undefined);
});
test('versioned KaTeX assets stay available from the verified offline shell', async () => {
  const app = fixture(), release = app.publish('math'), active = app.worker(release.build, true);
  await active.install();
  app.setOffline(true);
  const base = '/shell/' + release.build;
  assert.equal(await (await active.fetch(base + '/katex/katex.min.js')).text(), 'katex runtime');
  assert.equal(await (await active.fetch(base + '/katex/fonts/KaTeX_Main-Regular.woff2')).text(), 'katex font');
});
test('a page retains its exact build when deployment changes before its worker is installed', async () => {
  const app = fixture(), a = app.publish('page-A');
  const b = app.publish('page-B'), active = app.worker(b.build, true);
  await active.install();
  assert.equal(await (await active.fetch('/shell/' + a.build + '/app.js')).text(), 'page-A app');
  app.setOffline(true);
  assert.equal(await (await active.fetch('/shell/' + a.build + '/syntax/v1/moonbit.wasm')).text(), 'page-A/syntax/v1/moonbit.wasm');
});
test('an installed update is available on the next offline refresh without an online navigation', async () => {
  const app = fixture(), a = app.publish('before'), old = app.worker(a.build, true);
  await old.install();
  const b = app.publish('ready'), next = app.worker(b.build, true);
  await next.install();
  app.setOffline(true);
  assert.match(await (await next.fetch('/documents/one')).text(), /ready/);
});
test('online refresh repairs missing cached resources before returning its shell', async () => {
  const app = fixture(), a = app.publish('repair'), active = app.worker(a.build, true);
  await active.install();
  app.stores.get('ourdocs-shell-v3-' + a.build).delete('/shell/' + a.build + '/app.js');
  assert.match(await (await active.fetch('/documents/one')).text(), /repair/);
  assert.equal(await (await active.fetch('/shell/' + a.build + '/app.js')).text(), 'repair app');
});
test('offline refresh skips an incomplete latest cache and uses another complete build', async () => {
  const app = fixture(), a = app.publish('last-good'), active = app.worker(a.build, true);
  await active.install();
  const b = app.publish('lost-file'), next = app.worker(b.build, true);
  await next.install();
  app.stores.get('ourdocs-shell-v3-' + b.build).delete('/shell/' + b.build + '/app.js');
  app.setOffline(true);
  assert.match(await (await next.fetch('/documents/one')).text(), /last-good/);
});
test('versioned lazy resources repair corruption from the same exact manifest', async () => {
  const app = fixture(), a = app.publish('exact-repair'), active = app.worker(a.build, true);
  await active.install(); app.publish('newer');
  app.stores.get('ourdocs-shell-v3-' + a.build).set('/shell/' + a.build + '/syntax/v1/moonbit.wasm', new Response('bad cached bytes'));
  assert.equal(await (await active.fetch('/shell/' + a.build + '/syntax/v1/moonbit.wasm')).text(), 'exact-repair/syntax/v1/moonbit.wasm');
});

test('optional grammars cannot block a release and end up cached only after verification', async () => {
  const app = fixture(), a = app.publish('before-optional'), active = app.worker(a.build, true);
  await active.install();
  const path = '/syntax/languages/ocaml.wasm';
  const b = app.publish('after-optional', { [path]: 'ocaml grammar' });
  const url = '/shell/' + b.build + path;
  app.fail(url);
  assert.match(await (await active.fetch('/documents/one')).text(), /after-optional/);
  assert.equal((await active.fetch(url)).type, 'error');
  const cache = app.stores.get('ourdocs-shell-v3-' + b.build);
  assert.equal(cache.has(url), false);

  app.fail('');
  app.server.set(url, 'mismatched grammar');
  assert.equal((await active.fetch(url)).type, 'error');
  assert.equal(cache.has(url), false);
  app.server.set(url, 'ocaml grammar');
  assert.equal(await (await active.fetch(url)).text(), 'ocaml grammar');
  app.publish('newer', { [path]: 'new ocaml grammar' });
  app.setOffline(true);
  assert.equal(await (await active.fetch(url)).text(), 'ocaml grammar');
  cache.set(url, new Response('corrupt cached grammar'));
  assert.equal((await active.fetch(url)).type, 'error');
  assert.match(await (await active.fetch('/documents/one')).text(), /after-optional/);
});

test('workers never retry a failed automatic installation of the same build', async () => {
  const app = fixture(), a = app.publish('ready'), active = app.worker(a.build, true);
  await active.install();
  const b = app.publish('later'), base = '/shell/' + b.build;
  app.fail(base + '/styles.css');
  assert.match(await (await active.fetch('/documents/one')).text(), /ready/);
  app.fail('');
  assert.match(await (await active.fetch('/documents/one')).text(), /ready/);
  await assert.rejects(app.worker(b.build, true).install(), /already attempted/);
  assert.equal(app.requests.filter(path => path === base + '/styles.css').length, 1);
  assert.equal(app.requests.filter(path => path === base + '/app.js').length, 1);
  assert.equal((await active.fetch(base + '/app.js')).type, 'error');
  app.publish('new-version');
  assert.match(await (await active.fetch('/documents/one')).text(), /new-version/);
});

test('the Mermaid runtime is verified on demand and remains available offline', async () => {
  const app = fixture(), path = '/mermaid/render.js';
  const manifest = app.publish('with diagrams', {}, { [path]: 'renderer' });
  const url = '/shell/' + manifest.build + path;
  const worker = app.worker(manifest.build, true);
  await worker.install();
  assert.equal(app.requests.includes(url), false);
  app.server.set(url, 'wrong renderer');
  assert.equal((await worker.fetch(url)).type, 'error');
  app.server.set(url, 'renderer');
  assert.equal(await (await worker.fetch(url)).text(), 'renderer');
  app.setOffline(true);
  assert.equal(await (await worker.fetch(url)).text(), 'renderer');
});
