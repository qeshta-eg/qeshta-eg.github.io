// قشطة — لوحة الطلبات: عامل خدمة مستقل بنطاق /orders/ بس (مش بيلمس /app/ ولا الصفحات التانية).
const CACHE = 'qsh-orders-v1';
const SHELL = ['/orders/', '/orders/index.html', '/orders/manifest.webmanifest'];

self.addEventListener('install', e => {
  e.waitUntil(caches.open(CACHE).then(c => c.addAll(SHELL)).catch(() => {}).then(() => self.skipWaiting()));
});
self.addEventListener('activate', e => {
  e.waitUntil(caches.keys()
    .then(ks => Promise.all(ks.filter(k => k.startsWith('qsh-orders-') && k !== CACHE).map(k => caches.delete(k))))
    .then(() => self.clients.claim()));
});
self.addEventListener('fetch', e => {
  const r = e.request;
  if (r.method !== 'GET') return;            // بيانات اللوحة (POST) بتروح للسيرفر على طول
  const u = new URL(r.url);
  if (u.origin !== location.origin || !u.pathname.startsWith('/orders/')) return;
  if (r.mode === 'navigate') {
    // الشبكة الأول عشان التحديثات توصل، والنسخة المخزنة لما النت يقطع
    e.respondWith(fetch(r).catch(() => caches.match('/orders/index.html')));
    return;
  }
  e.respondWith(caches.match(r).then(hit => hit || fetch(r)));
});
