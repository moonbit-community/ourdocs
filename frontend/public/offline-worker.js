// Cache the application shell only. Private API data belongs to the
// account-scoped IndexedDB store and is never stored in this shared cache.
const build = new URL(self.location.href).searchParams.get('build');
// Keep compatibility installs separate from caches used by preceding workers.
const shellCache = 'ourdocs-shell-v2-' + build;
// This order is a registration wire contract: older clients hash the first five
// files. New assets must be appended without removing legacy digest support.
const files = ['/index.html', '/app.js', '/styles.css', '/editor.css', '/favicon.svg', '/syntax/v1/manifest.json'];
const syntaxPath = /^\/syntax\/v1\/[a-z-]+\.(?:js|mjs|wasm|scm)$/;
const hash = async response => Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', await response.clone().arrayBuffer())), byte => byte.toString(16).padStart(2, '0')).join('');
const fetchResource = async path => {
  const response = await fetch(new Request(path, {cache:'reload'}));
  // Consume each body before awaiting the whole batch. Installing workers can
  // throttle outstanding fetches until their response bodies have been drained.
  const body = await response.arrayBuffer();
  // Fetch has already decoded the body; its transport encoding and length no
  // longer describe the buffered bytes returned from Cache Storage.
  const headers = [...response.headers].filter(([name]) => name !== 'content-encoding' && name !== 'content-length');
  return new Response(body, {status:response.status, headers});
};
self.addEventListener('install', event => {
  event.waitUntil((async () => {
    if (!/^(?:[a-f0-9]{64}){5,6}$/.test(build || '')) throw new Error('Missing application build');
    const responses = await Promise.all(files.map(fetchResource));
    if (responses.some(response => !response.ok)) throw new Error('Incomplete application shell');
    const hashes = await Promise.all(responses.map(hash));
    const digest = hashes.slice(0, build.length / 64).join('');
    if (digest !== build) throw new Error('Application changed during installation');
    const manifest = await responses[5].clone().json();
    const entries = Object.entries(manifest);
    if (!entries.length || entries.length > 32 || entries.some(([path,sha]) => !syntaxPath.test(path) || !/^[a-f0-9]{64}$/.test(sha))) throw new Error('Invalid syntax manifest');
    const syntax = await Promise.all(entries.map(async ([path,sha]) => {
      const response = await fetchResource(path);
      if (!response.ok || await hash(response) !== sha) throw new Error('Incomplete syntax assets');
      return [path,response];
    }));
    const resources = [...files.map((path, index) => [path, responses[index]]), ...syntax];
    const cache = await caches.open(shellCache);
    // The manifest is a completion marker. An installed legacy identity must
    // never be repopulated with different syntax beneath an active editor.
    if (await cache.match(files[5])) {
      const matches = await Promise.all(resources.map(async ([path, response]) => {
        const previous = await cache.match(path);
        return previous && await hash(previous) === await hash(response);
      }));
      if (matches.some(value => !value)) throw new Error('Application changed under an installed build');
      return;
    }
    await Promise.all(resources.filter(([path]) => path !== files[5]).map(([path, response]) => cache.put(path, response)));
    await cache.put(files[5], responses[5]);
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
