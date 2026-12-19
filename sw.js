/* 피클톡 서비스워커
   - HTML/앱 셸: network-first (업데이트가 바로 반영되도록), 실패하면 캐시
   - 아이콘·매니페스트: cache-first
   - Supabase API: 절대 캐시하지 않음
*/
const CACHE = 'pickle-talk-v9';

self.addEventListener('install', e => {
  self.skipWaiting();
  e.waitUntil(caches.open(CACHE).then(c => c.addAll(['./', './index.html', './agent.html', './manifest.json', './icon.svg'])).catch(() => {}));
});

self.addEventListener('activate', e => {
  e.waitUntil(
    caches.keys()
      .then(keys => Promise.all(keys.filter(k => k !== CACHE).map(k => caches.delete(k))))
      .then(() => self.clients.claim())
  );
});

self.addEventListener('fetch', e => {
  const url = new URL(e.request.url);
  if (url.hostname.endsWith('supabase.co')) return;   // API는 손대지 않는다
  if (e.request.method !== 'GET') return;

  const isDoc = e.request.mode === 'navigate' || /\.html$|\/$/.test(url.pathname);

  if (isDoc) {
    e.respondWith(
      fetch(e.request)
        .then(res => {
          const copy = res.clone();
          caches.open(CACHE).then(c => c.put(e.request, copy)).catch(() => {});
          return res;
        })
        .catch(() => caches.match(e.request).then(hit => hit || caches.match('./index.html')))
    );
    return;
  }

  e.respondWith(
    caches.match(e.request).then(hit => hit || fetch(e.request).then(res => {
      const copy = res.clone();
      caches.open(CACHE).then(c => c.put(e.request, copy)).catch(() => {});
      return res;
    }))
  );
});
