/* Qeshta POS cashier service worker — v5 (2026-12-22.0730)
   Goal: installable PWA that NEVER serves a stale build.
   - versioned cache name; every old cache is deleted on activate
   - skipWaiting + clients.claim so a new build takes over immediately
   - navigations: network-first (no-store); cache only as an offline fallback
*/
const BUILD = '2026-12-25.4598';
const CACHE = 'qsh-cash-' + BUILD;
const CORE = ['./cashier.html'];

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
        if (k !== CACHE && (k.indexOf('qsh-cash-') === 0 || k.indexOf('qsapp-') === 0)) return caches.delete(k);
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
    // only our own page; anything else under the origin goes straight to the network
    if (u.pathname.indexOf('/menu/cashier.html') < 0) return;
    e.respondWith((async function () {
      const c = await caches.open(CACHE);
      try {
        const res = await fetch(r, { cache: 'no-store' });
        if (res && res.ok) c.put('./cashier.html', res.clone());
        return res;
      } catch (err) {
        return (await c.match('./cashier.html')) || Response.error();
      }
    })());
    return;
  }
});
