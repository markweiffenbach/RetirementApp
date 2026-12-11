// Service Worker: hält die Programmdateien für den Offline-Betrieb vor.
// Es werden ausschließlich die eigenen (leeren) Programmdateien zwischengespeichert – niemals Nutzerdaten.
declare const __VERSION__: string;
declare const __FILES__: string[];

const sw = self as unknown as ServiceWorkerGlobalScope;
const CACHE = 'rente-' + __VERSION__;

sw.addEventListener('install', (event: ExtendableEvent) => {
  event.waitUntil((async () => {
    const cache = await caches.open(CACHE);
    await cache.addAll(__FILES__.map((f) => new Request(f, { cache: 'reload' })));
    await sw.skipWaiting();
  })());
});

sw.addEventListener('activate', (event: ExtendableEvent) => {
  event.waitUntil((async () => {
    for (const key of await caches.keys()) if (key.startsWith('rente-') && key !== CACHE) await caches.delete(key);
    await sw.clients.claim();
  })());
});

sw.addEventListener('fetch', (event: FetchEvent) => {
  const request = event.request;
  const url = new URL(request.url);
  if (request.method !== 'GET' || url.origin !== sw.location.origin) return;
  // Die Gesundheits-App liegt im Unterordner gesundheit/ und hat einen eigenen Service Worker
  if (url.pathname.startsWith(new URL('gesundheit/', sw.registration.scope).pathname)) return;
  event.respondWith((async () => {
    const cache = await caches.open(CACHE);
    const isPage = request.mode === 'navigate';
    const cached = await cache.match(isPage ? './' : request, { ignoreSearch: true });
    if (cached) return cached;
    try {
      return await fetch(request);
    } catch {
      return (await cache.match('./')) ?? Response.error();
    }
  })());
});
