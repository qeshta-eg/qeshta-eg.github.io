/* Qeshta POS service worker.
   Purpose: make the cashier page installable. It deliberately does NOT cache anything,
   so a new publish is always fetched from the network and the in-app «تحديث» button
   keeps working exactly as before. */
self.addEventListener('install', function (e) { self.skipWaiting(); });
self.addEventListener('activate', function (e) { e.waitUntil(self.clients.claim()); });
self.addEventListener('fetch', function (e) {
  /* no respondWith: the request goes straight to the network, no cache, no stale build */
});
