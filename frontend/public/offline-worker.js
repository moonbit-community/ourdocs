// Cache the application shell only. Private API data belongs to the
// account-scoped IndexedDB store and is never stored in this shared cache.
const shellCache = 'ourdocs-shell-v1';
const files = ['/index.html', '/app.js', '/styles.css', '/editor.css', '/favicon.svg'];
self.addEventListener('install', event => {
  event.waitUntil(caches.open(shellCache).then(cache => cache.addAll(files.map(path => new Request(path, { cache: 'reload' })))));
});
self.addEventListener('activate', event => event.waitUntil(self.clients.claim()));
self.addEventListener('fetch', event => {
  const url = new URL(event.request.url);
  if (url.origin !== self.location.origin || event.request.method !== 'GET') return;
  const navigation = event.request.mode === 'navigate' &&
    (url.pathname === '/' || url.pathname === '/login' || url.pathname.startsWith('/documents/') || url.pathname.startsWith('/spaces/'));
  if (!navigation && !files.includes(url.pathname)) return;
  const key = navigation ? '/index.html' : url.pathname;
  event.respondWith((async () => {
    const cache = await caches.open(shellCache);
    try {
      const response = await fetch(event.request);
      if (response.ok) event.waitUntil(cache.put(key, response.clone()).catch(() => {}));
      return response;
    } catch {
      return await cache.match(key) || Response.error();
    }
  })());
});
