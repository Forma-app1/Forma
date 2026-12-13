// لوحة فورما: عامل الخدمة للإشعارات بس (ما فيه كاش، اللوحة دايم تجيب أحدث بيانات)
self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", e => e.waitUntil(self.clients.claim()));

self.addEventListener("push", e => {
  let d = {};
  try { d = e.data ? e.data.json() : {}; } catch (_) { d = { body: e.data && e.data.text() }; }
  e.waitUntil(self.registration.showNotification(d.title || "لوحة فورما", {
    body: d.body || "",
    tag: d.tag || "forma-sale",
    icon: "icon-192.png?v=2",
    badge: "icon-192.png?v=2",
    data: { url: d.url || "./" },
    lang: "ar",
    dir: "rtl",
  }));
});

self.addEventListener("notificationclick", e => {
  e.notification.close();
  const url = (e.notification.data && e.notification.data.url) || "./";
  e.waitUntil((async () => {
    const all = await self.clients.matchAll({ type: "window", includeUncontrolled: true });
    for (const c of all) if (c.url.includes("/admin/")) { await c.focus(); return; }
    await self.clients.openWindow(url);
  })());
});
