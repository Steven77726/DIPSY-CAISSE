const CACHE='dipsy-shell-v20';
const ROOT=self.registration.scope;
self.addEventListener('install',event=>{event.waitUntil((async()=>{
 const cache=await caches.open(CACHE);const response=await fetch(new Request(ROOT,{cache:'reload'}));if(!response.ok)throw Error('Shell unavailable');
 const html=await response.clone().text();const assets=new Set([new URL('favicon.svg',ROOT).href]);
 for(const match of html.matchAll(/(?:src|href)=["']([^"']+\.(?:js|css)(?:\?[^"']*)?)["']/g)){const url=new URL(match[1],ROOT);if(url.origin===self.location.origin&&url.href.startsWith(ROOT))assets.add(url.href);}
 // Cache the complete starting shell before activation can remove the previous version.
 await cache.addAll([...assets].map(url=>new Request(url,{cache:'reload'})));await cache.put(ROOT,response);
})());});
self.addEventListener('activate',event=>{event.waitUntil((async()=>{await Promise.all((await caches.keys()).filter(k=>k.startsWith('dipsy-shell-')&&k!==CACHE).map(k=>caches.delete(k)));await self.clients.claim();})());});
self.addEventListener('fetch',event=>{
 const url=new URL(event.request.url);if(event.request.method!=='GET'||url.origin!==self.location.origin||!event.request.url.startsWith(ROOT))return;
 event.respondWith(fetch(event.request,event.request.mode==='navigate'?{cache:'no-cache'}:undefined).then(response=>{if(response.ok&&response.type==='basic'){const copy=response.clone();caches.open(CACHE).then(c=>c.put(event.request,copy));}return response;}).catch(()=>caches.match(event.request).then(async cached=>cached||(event.request.mode==='navigate'?await caches.match(ROOT):null)||Response.error())));
});
