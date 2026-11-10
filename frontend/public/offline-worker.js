// Cache the application shell only. Private API data belongs to the
// account-scoped IndexedDB store and is never stored in this shared cache.
const build = new URL(self.location.href).searchParams.get('build');
const shellCache = 'ourdocs-shell-v1-' + build;
const files = ['/index.html', '/app.js', '/styles.css', '/editor.css', '/favicon.svg', '/syntax/v1/manifest.json'];
const syntaxPath = /^\/syntax\/v1\/[a-z-]+\.(?:js|mjs|wasm|scm)$/;
const hash = async response => Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', await response.clone().arrayBuffer())), byte => byte.toString(16).padStart(2, '0')).join('');
self.addEventListener('install', event => {
  event.waitUntil((async () => {
    if (!/^[a-f0-9]{384}$/.test(build || '')) throw new Error('Missing application build');
    const responses = await Promise.all(files.map(path => fetch(new Request(path, {cache:'reload'}))));
    if (responses.some(response => !response.ok)) throw new Error('Incomplete application shell');
    const hashes = await Promise.all(responses.map(hash));
    const digest = hashes.join('');
    if (digest !== build) throw new Error('Application changed during installation');
    const manifest = await responses[5].clone().json();
    const entries = Object.entries(manifest);
    if (!entries.length || entries.length > 32 || entries.some(([path,sha]) => !syntaxPath.test(path) || !/^[a-f0-9]{64}$/.test(sha))) throw new Error('Invalid syntax manifest');
    const syntax = await Promise.all(entries.map(async ([path,sha]) => {
      const response = await fetch(new Request(path, {cache:'reload'}));
      if (!response.ok || await hash(response) !== sha) throw new Error('Incomplete syntax assets');
      return [path,response];
    }));
    const cache = await caches.open(shellCache);
    await Promise.all(files.map((path, index) => cache.put(path, responses[index])));
    await Promise.all(syntax.map(([path,response]) => cache.put(path,response)));
  })());
});
self.addEventListener('activate', event => event.waitUntil(self.clients.claim()));
self.addEventListener('fetch', event => {
  const url = new URL(event.request.url);
  if (url.origin !== self.location.origin || event.request.method !== 'GET') return;
  if (url.searchParams.has('__ourdocs_shell')) return;
  const navigation = event.request.mode === 'navigate' &&
    (url.pathname === '/' || url.pathname === '/login' || url.pathname.startsWith('/documents/') || url.pathname.startsWith('/spaces/'));
  if (!navigation && !files.includes(url.pathname) && !syntaxPath.test(url.pathname)) return;
  const key = navigation ? '/index.html' : url.pathname;
  event.respondWith((async () => {
    const cache = await caches.open(shellCache);
    // An active editor uses one installed cohort; a changed application digest
    // installs a separate worker and waits until the old clients are closed.
    return await cache.match(key) || Response.error();
  })());
});
