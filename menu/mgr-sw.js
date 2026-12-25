/* Qeshta manager code-confirm service worker — v1 (2026-12-26.4700)
   Same rules as the cashier SW: versioned cache, skipWaiting, network-first
   navigations so a new build is never masked by a stale cache. */
const BUILD = '2026-12-26.4700';
const CACHE = 'qsh-mgr-' + BUILD;
const CORE = ['./mgr.html'];

self.addEventListener('install', function (e) {
  self.skipWaiting();
  e.waitUntil(caches.open(CACHE).then(function (c) {
    return Promise.all(CORE.map(function (u) {
      return c.add(new Request(u, { cache: 'reload' })).catch(function () {});
    }));
  }));
});

self.addEventListener('activate', function (e) {
  e.waitUntil(
    caches.keys().then(function (keys) {
      return Promise.all(keys.map(function (k) {
        if (k !== CACHE && k.indexOf('qsh-mgr-') === 0) return caches.delete(k);
      }));
    }).then(function () { return self.clients.claim(); })
  );
});

self.addEventListener('message', function (e) {
  if (e.data === 'skip-waiting' && self.skipWaiting) self.skipWaiting();
});

self.addEventListener('fetch', function (e) {
  const r = e.request;
  if (r.method !== 'GET') return;
  const u = new URL(r.url);
  if (u.origin !== self.location.origin) return;

  if (r.mode === 'navigate') {
    e.respondWith(
      fetch(new Request(r.url, { cache: 'no-store' })).then(function (res) {
        const cp = res.clone();
        caches.open(CACHE).then(function (c) { c.put('./mgr.html', cp); }).catch(function () {});
        return res;
      }).catch(function () {
        return caches.match('./mgr.html').then(function (m) { return m || fetch(r); });
      })
    );
    return;
  }
  e.respondWith(caches.match(r).then(function (m) { return m || fetch(r); }));
});
