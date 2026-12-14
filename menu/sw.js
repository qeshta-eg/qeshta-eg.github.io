// Cache version changes with every publish (BUILD is the hash of app.html, the POS page that changes most).
const BUILD='bd66724482'  ;
const CACHE='menu-'+BUILD;
const CORE=['./','index.html','manifest.webmanifest','icon-192.png','icon-512.png'];
self.addEventListener('install',e=>{
  e.waitUntil(caches.open(CACHE).then(c=>Promise.all(CORE.map(u=>c.add(new Request(u,{cache:'reload'}))))).then(()=>self.skipWaiting()));
});
self.addEventListener('activate',e=>{
  e.waitUntil(caches.keys().then(ks=>Promise.all(ks.filter(k=>k!==CACHE).map(k=>caches.delete(k)))).then(()=>self.clients.claim()));
});
function timeout(ms){return new Promise((_,r)=>setTimeout(()=>r(new Error('timeout')),ms))}
self.addEventListener('fetch',e=>{
  const r=e.request;
  if(r.method!=='GET') return;
  const u=new URL(r.url);
  if(r.mode==='navigate'){
    // network first (so updates are never stuck), cache when the network is slow or gone
    e.respondWith((async()=>{
      const c=await caches.open(CACHE);
      try{
        const res=await Promise.race([fetch(r,{cache:'no-store'}),timeout(4000)]);
        if(res&&res.ok) c.put('index.html',res.clone());
        return res;
      }catch(_){
        return (await c.match('index.html'))||(await c.match('./'))||Response.error();
      }
    })());
    return;
  }
  const ok=u.origin===location.origin||u.hostname==='fonts.googleapis.com'||u.hostname==='fonts.gstatic.com';
  if(!ok) return;
  // everything else: cached copy first, refreshed in the background
  e.respondWith(caches.open(CACHE).then(async c=>{
    const hit=await c.match(r);
    const net=fetch(r).then(res=>{if(res&&(res.ok||res.type==='opaque')) c.put(r,res.clone());return res}).catch(()=>hit);
    return hit||net;
  }));
});
