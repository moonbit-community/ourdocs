// Pre-code-block registration, cache and routing contract for upgrade acceptance.
// Drain bodies during fixture setup to support Chromium's install fetch limit.
const build = new URL(self.location.href).searchParams.get('build');
const shellCache = 'ourdocs-shell-v1-' + build;
const files = ['/index.html', '/app.js', '/styles.css', '/editor.css', '/favicon.svg'];
self.addEventListener('install', event => {
  event.waitUntil((async () => {
    if (!/^[a-f0-9]{320}$/.test(build || '')) throw new Error('Missing application build');
    const responses = await Promise.all(files.map(async path => {
      const response = await fetch(new Request(path, {cache:'reload'}));
      return new Response(await response.arrayBuffer(), {status:response.status, headers:response.headers});
    }));
    if (responses.some(response => !response.ok)) throw new Error('Incomplete application shell');
    const hashes = await Promise.all(responses.map(async response => Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', await response.clone().arrayBuffer())), byte => byte.toString(16).padStart(2, '0')).join('')));
    if (hashes.join('') !== build) throw new Error('Application changed during installation');
    const cache = await caches.open(shellCache);
    await Promise.all(files.map((path, index) => cache.put(path, responses[index])));
  })());
});
self.addEventListener('activate', event => event.waitUntil(self.clients.claim()));
self.addEventListener('fetch', event => {
  const url = new URL(event.request.url);
  if (url.origin !== self.location.origin || event.request.method !== 'GET') return;
  if (url.searchParams.has('__ourdocs_shell')) return;
  const navigation = event.request.mode === 'navigate' &&
    (url.pathname === '/' || url.pathname === '/login' || url.pathname.startsWith('/documents/') || url.pathname.startsWith('/spaces/'));
  if (!navigation && !files.includes(url.pathname)) return;
  const key = navigation ? '/index.html' : url.pathname;
  event.respondWith((async () => {
    const cache = await caches.open(shellCache);
    return await cache.match(key) || Response.error();
  })());
});
