// Public shell transport only. Private APIs and IndexedDB never enter these caches.
const parameters = new URL(self.location.href).searchParams;
const release = parameters.get('release'), build = parameters.get('build');
const legacyCache = 'ourdocs-shell-v2-' + build;
const legacyFiles = ['/index.html', '/app.js', '/styles.css', '/editor.css', '/favicon.svg', '/syntax/v1/manifest.json'];
const syntaxPath = /^\/syntax\/v1\/[a-z-]+\.(?:js|mjs|wasm|scm)$/;
const katexPath = /^\/katex\/(?:katex\.min\.(?:js|css)|fonts\/KaTeX_[A-Za-z0-9-]+\.woff2)$/;
const lazySyntaxPath = /^\/syntax\/languages\/[a-z-]+\.(?:wasm|scm)$/;
const lazyMermaidPath = /^\/mermaid\/render\.js$/;
const validBuild = value => /^[a-f0-9]{64}$/.test(value || '');
const validPath = path => legacyFiles.includes(path) || syntaxPath.test(path) || katexPath.test(path);
const cacheName = id => 'ourdocs-shell-v3-' + id;
const prefix = id => '/shell/' + id;
const metadataName = 'ourdocs-shell-routing-v1';
const hash = async response => Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', await response.clone().arrayBuffer())), byte => byte.toString(16).padStart(2, '0')).join('');
async function resource(path) {
  const response = await fetch(new Request(path, { cache: 'no-store', signal: AbortSignal.timeout(10000) }));
  // Drain bodies before starting more fetches: installing workers throttle them.
  const bytes = await response.arrayBuffer();
  const headers = [...response.headers].filter(([name]) => !['content-encoding', 'content-length'].includes(name));
  if (!response.ok) throw new Error('Incomplete application shell');
  return new Response(bytes, { status: response.status, headers });
}
function validate(manifest, expected) {
  if (manifest?.version !== 3 || !validBuild(manifest.build) || expected && manifest.build !== expected ||
      !manifest.files || Array.isArray(manifest.files)) throw new Error('Invalid application manifest');
  const entries = Object.entries(manifest.files);
  if (entries.length > 64 || legacyFiles.some(path => !manifest.files[path]) ||
      entries.some(([path, digest]) => !validPath(path) || !validBuild(digest))) throw new Error('Invalid application manifest');
  for (const [lazy, pathPattern, limit] of [[manifest.lazySyntax, lazySyntaxPath, 64], [manifest.lazyMermaid, lazyMermaidPath, 1]]) {
    if (lazy === undefined) continue;
    if (!lazy || typeof lazy !== 'object' || Array.isArray(lazy)) throw new Error('Invalid optional asset manifest');
    const entries = Object.entries(lazy);
    if (entries.length > limit || entries.some(([path, digest]) => !pathPattern.test(path) || !validBuild(digest))) {
      throw new Error('Invalid optional asset manifest');
    }
  }
  return manifest;
}
const pending = new Map();
async function complete(cache, id) {
  try {
    const marker = await cache.match(prefix(id) + '/.complete');
    if (!marker) return false;
    const manifest = validate(await marker.json(), id);
    for (const [path, digest] of Object.entries(manifest.files)) {
      const response = await cache.match(prefix(id) + path);
      if (!response || await hash(response) !== digest) return false;
    }
    return true;
  } catch { return false; }
}
async function installRelease(manifest) {
  validate(manifest);
  if (pending.has(manifest.build)) return pending.get(manifest.build);
  const install = async () => {
    const cache = await caches.open(cacheName(manifest.build)), base = prefix(manifest.build);
    const completed = await cache.match(base + '/.complete');
    if (completed) {
      if (await completed.text() !== JSON.stringify(manifest)) throw new Error('Application changed under an installed build');
      if (await complete(cache, manifest.build)) return cache;
    }
    const metadata = await caches.open(metadataName);
    const attemptKey = '/__ourdocs_attempted/' + manifest.build;
    if (await metadata.match(attemptKey)) throw new Error('Automatic application installation already attempted');
    await metadata.put(attemptKey, new Response('attempted'));
    await downloadRelease(cache, base, manifest);
    await metadata.delete(attemptKey).catch(() => {});
    return cache;
  };
  const locks = self.navigator?.locks;
  const job = locks ? locks.request('ourdocs-shell-install-' + manifest.build, install) : install();
  pending.set(manifest.build, job);
  try { return await job; } finally { pending.delete(manifest.build); }
}
async function downloadRelease(cache, base, manifest) {
  for (const [path, digest] of Object.entries(manifest.files)) {
    const url = base + path;
    const cached = await cache.match(url);
    if (cached && await hash(cached) === digest) continue;
    const response = await resource(url + '?__ourdocs_shell=1');
    if (await hash(response) !== digest) throw new Error('Application digest mismatch');
    await cache.put(url, response);
  }
  const html = await (await cache.match(base + '/index.html')).text();
  if (!html.includes('name="ourdocs-build" content="' + manifest.build + '"')) throw new Error('Unbound application HTML');
  const syntax = await (await cache.match(base + '/syntax/v1/manifest.json')).json();
  const syntaxEntries = Object.entries(syntax);
  if (!syntaxEntries.length || syntaxEntries.length > 64 - legacyFiles.length ||
      syntaxEntries.some(([path, digest]) => !syntaxPath.test(path) || manifest.files[path] !== digest) ||
      Object.keys(manifest.files).some(path => syntaxPath.test(path) && syntax[path] !== manifest.files[path])) throw new Error('Incomplete syntax manifest');
  // Completion is published last; an interrupted install cannot be navigated.
  await cache.put(base + '/.complete', new Response(JSON.stringify(manifest)));
}
async function latest(expected) {
  const response = await resource('/shell.json?__ourdocs_shell=1');
  const manifest = validate(await response.json(), expected);
  const cache = await installRelease(manifest);
  await (await caches.open(metadataName)).put('/__ourdocs_latest', new Response(manifest.build));
  return { cache, build: manifest.build };
}
async function exact(id) {
  const response = await resource(prefix(id) + '/shell.json?__ourdocs_shell=1');
  return installRelease(validate(await response.json(), id));
}
async function installLegacy() {
  if (!/^(?:[a-f0-9]{64}){5,6}$/.test(build || '')) throw new Error('Missing application build');
  const responses = [];
  for (const path of legacyFiles) responses.push(await resource(path));
  const hashes = await Promise.all(responses.map(hash));
  if (hashes.slice(0, build.length / 64).join('') !== build) throw new Error('Application changed during installation');
  const manifest = await responses[5].clone().json(), entries = Object.entries(manifest);
  const pinned = /name="ourdocs-build" content="([a-f0-9]{64})"/.exec(await responses[0].clone().text());
  if (!entries.length || entries.length > 32 || entries.some(([path, sha]) => !syntaxPath.test(path) || !validBuild(sha))) throw new Error('Invalid syntax manifest');
  const resources = legacyFiles.map((path, index) => [path, responses[index]]);
  for (const [path, digest] of entries) {
    const response = await resource(path);
    if (await hash(response) !== digest) throw new Error('Incomplete syntax assets');
    resources.push([path, response]);
  }
  const cache = await caches.open(legacyCache);
  if (await cache.match(legacyFiles[5])) {
    for (const [path, response] of resources) {
      const old = await cache.match(path);
      if (!old || await hash(old) !== await hash(response)) throw new Error('Application changed under an installed build');
    }
  } else {
    for (const [path, response] of resources.filter(([path]) => path !== legacyFiles[5])) await cache.put(path, response);
    await cache.put(legacyFiles[5], responses[5]);
  }
  // Existing five-/six-file clients can install HTML already using pinned URLs.
  if (pinned) await latest(pinned[1]);
}
async function pinLegacyClients() {
  const active = self.registration?.active;
  if (!active) return;
  const oldBuild = new URL(active.scriptURL).searchParams.get('build');
  if (!/^(?:[a-f0-9]{64}){5,6}$/.test(oldBuild || '')) return;
  const names = await caches.keys();
  const oldCache = ['ourdocs-shell-v2-', 'ourdocs-shell-v1-'].map(name => name + oldBuild).find(name => names.includes(name));
  if (!oldCache) return;
  const metadata = await caches.open(metadataName);
  await metadata.put('/__ourdocs_legacy', new Response(oldCache));
  for (const client of await self.clients.matchAll({ type: 'all', includeUncontrolled: true })) {
    const key = '/__ourdocs_client/' + client.id;
    if (!await metadata.match(key)) await metadata.put(key, new Response(oldCache));
  }
}
self.addEventListener('install', event => event.waitUntil((async () => {
  if (release) {
    if (!validBuild(release)) throw new Error('Invalid application build');
    await exact(release);
    await (await caches.open(metadataName)).put('/__ourdocs_latest', new Response(release));
  } else await installLegacy();
  await pinLegacyClients();
  await self.skipWaiting();
})()));
self.addEventListener('activate', event => event.waitUntil(self.clients.claim()));
self.addEventListener('message', event => {
  if (event.data?.kind !== 'SHELL_READY' || !validBuild(event.data.build) || !event.ports?.[0]) return;
  event.waitUntil((async () => {
    const cache = await caches.open(cacheName(event.data.build));
    event.ports[0].postMessage(await complete(cache, event.data.build));
  })());
});
async function fallback() {
  const metadata = await caches.open(metadataName);
  const saved = await metadata.match('/__ourdocs_latest');
  const candidates = [saved ? await saved.text() : release, release,
    ...(await caches.keys()).filter(name => name.startsWith('ourdocs-shell-v3-')).reverse().map(name => name.slice('ourdocs-shell-v3-'.length))];
  for (const id of [...new Set(candidates)].filter(validBuild)) {
    const cache = await caches.open(cacheName(id));
    if (await complete(cache, id)) return cache.match(prefix(id) + '/index.html');
  }
  if (build) return (await caches.open(legacyCache)).match('/index.html');
}
async function navigate() {
  try {
    const current = await latest();
    return await current.cache.match(prefix(current.build) + '/index.html');
  } catch {
    return await fallback() || Response.error();
  }
}
async function legacyResource(event, path) {
  const metadata = await caches.open(metadataName);
  const pin = event.clientId && await metadata.match('/__ourdocs_client/' + event.clientId);
  const previous = !pin && await metadata.match('/__ourdocs_legacy');
  const name = pin ? await pin.text() : previous ? await previous.text() : build ? legacyCache : null;
  if (!name) return Response.error();
  // Inherit the tab's old cohort when it starts a legacy syntax worker.
  if (event.resultingClientId) await metadata.put('/__ourdocs_client/' + event.resultingClientId, new Response(name));
  return await (await caches.open(name)).match(path) || Response.error();
}
async function lazyResource(id, path, group) {
  try {
    const url = prefix(id) + path;
    const markerPath = prefix(id) + '/.complete';
    const cache = await caches.open(cacheName(id));
    const marker = await cache.match(markerPath) || await (await exact(id)).match(markerPath);
    const digest = validate(await marker.json(), id)[group]?.[path];
    if (!digest) return Response.error();
    const cached = await cache.match(url);
    if (cached && await hash(cached) === digest) return cached;
    const response = await resource(url + '?__ourdocs_shell=1');
    if (await hash(response) !== digest) return Response.error();
    await cache.put(url, response.clone()).catch(() => {});
    return response;
  } catch { return Response.error(); }
}
self.addEventListener('fetch', event => {
  const url = new URL(event.request.url);
  if (url.origin !== self.location.origin || event.request.method !== 'GET' || url.searchParams.has('__ourdocs_shell')) return;
  const navigation = event.request.mode === 'navigate' &&
    (['/', '/login'].includes(url.pathname) || url.pathname.startsWith('/documents/') || url.pathname.startsWith('/spaces/'));
  if (navigation) { event.respondWith(navigate()); return; }
  const versioned = /^\/shell\/([a-f0-9]{64})(\/.+)$/.exec(url.pathname);
  if (versioned) {
    if (lazySyntaxPath.test(versioned[2])) {
      event.respondWith(lazyResource(versioned[1], versioned[2], 'lazySyntax'));
      return;
    }
    if (lazyMermaidPath.test(versioned[2])) {
      event.respondWith(lazyResource(versioned[1], versioned[2], 'lazyMermaid'));
      return;
    }
    if (!validPath(versioned[2])) return;
    event.respondWith((async () => {
      let cache = await caches.open(cacheName(versioned[1]));
      const markerPath = prefix(versioned[1]) + '/.complete';
      let marker = await cache.match(markerPath);
      let expected, response;
      try {
        expected = marker && validate(await marker.json(), versioned[1]).files[versioned[2]];
        response = expected && await cache.match(url.pathname);
      } catch {}
      if (!response || await hash(response) !== expected) {
        try {
          cache = await exact(versioned[1]);
          marker = await cache.match(markerPath);
          expected = validate(await marker.json(), versioned[1]).files[versioned[2]];
          response = expected && await cache.match(url.pathname);
        } catch { return Response.error(); }
        if (!response || await hash(response) !== expected) return Response.error();
      }
      return response || Response.error();
    })());
  } else if (legacyFiles.includes(url.pathname) || syntaxPath.test(url.pathname)) {
    event.respondWith(legacyResource(event, url.pathname));
  }
});
