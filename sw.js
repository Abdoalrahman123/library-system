// Online-first app. Never store orders, client documents, API replies or auth data.
self.addEventListener('fetch', event => {
  const url = new URL(event.request.url);
  if (event.request.mode !== 'navigate' || event.request.method !== 'GET' ||
      url.origin !== self.location.origin || !url.href.startsWith(self.registration.scope)) return;
  event.respondWith(fetch(event.request, {cache: 'no-cache'}).catch(() => new Response(
    '<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>مطبعة المهندس</title><body style="font:18px Tahoma,sans-serif;color:#102859;text-align:center;margin:15vh auto;padding:1rem"><h1>مطبعة المهندس</h1><p>محتاج اتصال بالإنترنت لفتح البرنامج ومزامنة الطلبات.</p><button style="font:inherit;background:#134ba5;color:white;padding:12px 20px;border:0;border-radius:10px" onclick="location.reload()">إعادة المحاولة</button></body></html>',
    {status:503,headers:{'Content-Type':'text/html; charset=utf-8','Cache-Control':'no-store'}})));
});
