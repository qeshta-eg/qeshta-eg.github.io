const C='mol-shell-v2';
const SHELL=['./','./index.html','./manifest.webmanifest'];
self.addEventListener('install',e=>{
 e.waitUntil(caches.open(C).then(c=>Promise.all(SHELL.map(u=>c.add(u).catch(()=>{})))).then(()=>self.skipWaiting()));
});
self.addEventListener('activate',e=>{
 e.waitUntil(caches.keys().then(ks=>Promise.all(ks.filter(k=>k!==C).map(k=>caches.delete(k)))).then(()=>self.clients.claim()));
});
self.addEventListener('fetch',e=>{
 const r=e.request;
 if(r.method!=='GET')return;
 const u=new URL(r.url);
 if(u.origin!==location.origin)return;           // API calls always go to the network
 if(r.mode==='navigate'){
  e.respondWith(fetch(r).then(res=>{const cp=res.clone();caches.open(C).then(c=>c.put('./index.html',cp));return res})
   .catch(()=>caches.match('./index.html')));
  return;
 }
 e.respondWith(caches.match(r).then(hit=>hit||fetch(r).then(res=>{const cp=res.clone();caches.open(C).then(c=>c.put(r,cp));return res})));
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
