// TRACE IT — Service Worker
// Cache version: bump this string to force a cache refresh on update.
const CACHE_NAME = 'traceit-v1';

// App shell resources cached on install.
const SHELL = [
  '/TRACEIT/',
  '/TRACEIT/index.php',
  '/TRACEIT/dashboard.php',
  '/TRACEIT/assets/style.css',
  '/TRACEIT/assets/app.js',
  '/TRACEIT/manifest.json',
];

// ── Install: pre-cache app shell ─────────────────────────────────────────────
self.addEventListener('install', event => {
  event.waitUntil(
    caches.open(CACHE_NAME).then(cache => cache.addAll(SHELL))
  );
  // Activate the new SW immediately without waiting for old tabs to close.
  self.skipWaiting();
});

// ── Activate: delete old caches ──────────────────────────────────────────────
self.addEventListener('activate', event => {
  event.waitUntil(
    caches.keys().then(keys =>
      Promise.all(
        keys
          .filter(key => key !== CACHE_NAME)
          .map(key => caches.delete(key))
      )
    )
  );
  // Take control of all open pages right away.
  self.clients.claim();
});

// ── Fetch: network-first with cache fallback for same-origin requests ────────
self.addEventListener('fetch', event => {
  // Only intercept same-origin GET requests (skip API calls, external tiles, etc.)
  const url = new URL(event.request.url);
  if (
    event.request.method !== 'GET' ||
    url.origin !== self.location.origin ||
    url.pathname.startsWith('/TRACEIT/api/')
  ) {
    return; // let the browser handle it normally
  }

  event.respondWith(
    fetch(event.request)
      .then(networkResponse => {
        // Update the cache with the fresh response in the background.
        const clone = networkResponse.clone();
        caches.open(CACHE_NAME).then(cache => cache.put(event.request, clone));
        return networkResponse;
      })
      .catch(() =>
        // Network failed — serve from cache if available.
        caches.match(event.request)
      )
  );
});
