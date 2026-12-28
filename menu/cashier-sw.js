/* Qeshta POS service worker — v6 (2026-12-29.4700)
   Never serve a stale POS page or a stale version.json.
   - /menu/ navigations: network-first (cache:'no-store'); cache only as an offline fallback
   - version.json / *.json / *.webmanifest: network-first, never cache-first
   - images/fonts: cache-first with background refresh
   - skipWaiting + clients.claim so a new build takes over immediately
*/
const BUILD = '2026-12-29.4700';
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
        if (k !== CACHE && k.indexOf('qsh-cash-') === 0) return caches.delete(k);
      }));
    }).then(function () { return self.clients.claim(); })
  );
});

self.addEventListener('message', function (e) {
  if (e.data === 'skip-waiting' && self.skipWaiting) self.skipWaiting();
});

function isStatic(u) {
  return /\.(png|jpe?g|webp|gif|svg|ico|woff2?|ttf)$/i.test(u.pathname);
}

self.addEventListener('fetch', function (e) {
  const r = e.request;
  if (r.method !== 'GET') return;
  const u = new URL(r.url);
  if (u.origin !== self.location.origin) return;

  if (r.mode === 'navigate') {
    if (u.pathname.indexOf('/menu/') !== 0) return;
    e.respondWith((async function () {
      const c = await caches.open(CACHE);
      try {
        const res = await fetch(r, { cache: 'no-store' });
        if (res && res.ok) c.put(r.url, res.clone());
        return res;
      } catch (err) {
        return (await c.match(r.url)) || (await c.match('./cashier.html')) || Response.error();
      }
    })());
    return;
  }

  if (/\.json$/i.test(u.pathname) || /\.webmanifest$/i.test(u.pathname)) {
    e.respondWith((async function () {
      const c = await caches.open(CACHE);
      try {
        const res = await fetch(r, { cache: 'no-store' });
        if (res && res.ok) c.put(r.url, res.clone());
        return res;
      } catch (err) {
        return (await c.match(r.url)) || Response.error();
      }
    })());
    return;
  }

  if (!isStatic(u)) return;

  e.respondWith(caches.open(CACHE).then(async function (c) {
    const hit = await c.match(r);
    const net = fetch(r).then(function (res) { if (res && (res.ok || res.type === 'opaque')) c.put(r, res.clone()); return res; }).catch(function () { return hit; });
    return hit || net;
  }));
});
