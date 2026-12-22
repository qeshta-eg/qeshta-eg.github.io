// Cache version changes with every publish (BUILD is the hash of index.html).
const BUILD='1500';
const CACHE='qsapp-'+BUILD;
const CORE=['./','index.html','manifest.webmanifest'];
self.addEventListener('install',e=>{
  e.waitUntil(caches.open(CACHE).then(c=>Promise.all(CORE.map(u=>c.add(new Request(u,{cache:'reload'}))))).then(()=>self.skipWaiting()));
});
self.addEventListener('activate',e=>{
  e.waitUntil(caches.keys().then(ks=>Promise.all(ks.filter(k=>k.startsWith('qsapp-')&&k!==CACHE).map(k=>caches.delete(k)))).then(()=>self.clients.claim()));
});
function timeout(ms){return new Promise((_,r)=>setTimeout(()=>r(new Error('timeout')),ms))}
self.addEventListener('fetch',e=>{
  const r=e.request;
  if(r.method!=='GET') return;
  const u=new URL(r.url);
  if(r.mode==='navigate'){
    // NEVER intercept the POS (cashier) pages: they live under /menu/ and have their own worker.
    // Intercepting them here could answer a cashier refresh with the customer app shell.
    if(u.pathname.indexOf('/menu/')===0) return;
    if(u.pathname!=='/'&&u.pathname!=='/index.html') return;
    // network first (so updates are never stuck), cache when the network is slow or gone
    e.respondWith((async()=>{
      const c=await caches.open(CACHE);
      try{
        const res=await Promise.race([fetch(r,{cache:'no-store'}),timeout(8000)]);
        if(res&&res.ok) c.put('index.html',res.clone());
        return res;
      }catch(_){
        fetch(r,{cache:'reload'}).then(res=>{if(res&&res.ok)c.put('index.html',res.clone())}).catch(()=>{});
        return (await c.match('index.html'))||(await c.match('./'))||Response.error();
      }
    })());
    return;
  }
  if(u.origin===location.origin&&u.pathname.indexOf('/menu/')===0) return;
  const ok=u.origin===location.origin||u.hostname==='fonts.googleapis.com'||u.hostname==='fonts.gstatic.com';
  if(!ok) return;
  // everything else: cached copy first, refreshed in the background
  e.respondWith(caches.open(CACHE).then(async c=>{
    const hit=await c.match(r);
    const net=fetch(r).then(res=>{if(res&&(res.ok||res.type==='opaque')) c.put(r,res.clone());return res}).catch(()=>hit);
    return hit||net;
  }));
});
