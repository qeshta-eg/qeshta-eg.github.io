// قشطة — لوحة الطلبات: عامل خدمة مستقل بنطاق /orders/ بس (مش بيلمس /app/ ولا الصفحات التانية).
const CACHE = 'qsh-orders-v14';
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
    e.respondWith(fetch(r,{cache:'reload'}).catch(() => caches.match('/orders/index.html')));
    return;
  }
  e.respondWith(caches.match(r).then(hit => hit || fetch(r)));
});

/* ---- Web Push: إشعارات النظام ---- */
self.addEventListener('push',function(e){
  var d={};
  try{d=e.data?e.data.json():{}}catch(_){try{d={title:'طلب جديد',body:e.data.text()}}catch(__){d={}}}
  var title=d.title||'طلب جديد';
  var opts={body:d.body||'',icon:'./icon-192.png',badge:'./icon-192.png',tag:d.tag||'order',renotify:true,requireInteraction:true,silent:false,data:{url:d.url||'./'},vibrate:[220,120,220]};
  e.waitUntil(self.registration.showNotification(title,opts));
});
self.addEventListener('notificationclick',function(e){
  e.notification.close();
  var u=(e.notification.data&&e.notification.data.url)||'./';
  e.waitUntil(self.clients.matchAll({type:'window',includeUncontrolled:true}).then(function(cs){
    for(var i=0;i<cs.length;i++){try{if(cs[i].url.indexOf(self.registration.scope)===0){return cs[i].focus()}}catch(_){}}
    return self.clients.openWindow(u);
  }));
});
