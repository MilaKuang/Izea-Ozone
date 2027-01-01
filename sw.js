// one number per release: here, APP_VERSION and the scan-feed.js?v= line in index.html and partner/index.html
const V = "199", CACHE = "repack-ledger-v" + V;
// the card name reader is large and rarely changes, so it lives in its own cache that app updates keep
const OCR_CACHE = "repack-ocr-1";
const ASSETS = ["./", "./index.html", "./supabase.js", "./config.js", "./manifest.webmanifest", "./icon-180.png", "./icon-192.png", "./icon-512.png", "./icon-mask-192.png", "./icon-mask-512.png", "./theme.css", "./theme.js", "./a11y.js", "./sound.js", "./partner/", "./partner/index.html", "./partner/manifest.webmanifest"];
// the barcode reader. Its address carries the version, so the kept copy is always the right one and is used without asking the network
const SCAN = ["./scan-feed.js", "./scan-worker.js", "./scan-core.js"].map(u => new Request(u + "?v=" + V, { cache: "reload" }));
// the barcode engine (versioned folder, never changes) is kept with the name reader so updates do not download it again
const ENGINE = ["./scan/zxing-3.1.8/zxing-reader.js", "./scan/zxing-3.1.8/zxing_reader.wasm"];

self.addEventListener("install", e => {
  e.waitUntil(Promise.all([
    caches.open(CACHE).then(c => c.addAll(ASSETS.concat(SCAN))),
    caches.open(OCR_CACHE).then(c => Promise.all(ENGINE.map(u => c.match(u).then(hit => hit || c.add(u))))).catch(() => {})
  ]).then(() => self.skipWaiting()));
});

self.addEventListener("activate", e => {
  e.waitUntil(
    caches.keys().then(keys => Promise.all(keys.filter(k => k !== CACHE && k !== OCR_CACHE).map(k => caches.delete(k)))).then(() => self.clients.claim())
  );
});

self.addEventListener("fetch", e => {
  if (e.request.method !== "GET" || new URL(e.request.url).origin !== location.origin) return;
  // card name reader: cache first, so it works with no signal once it has loaded one time
  const { pathname: path, search } = new URL(e.request.url);
  if (path.includes("/ocr/") || path.includes("/scan/zxing-")) {
    e.respondWith(caches.open(OCR_CACHE).then(c => c.match(e.request.url).then(hit => hit || fetch(e.request.url).then(res => { if (res.ok) c.put(e.request.url, res.clone()); return res; }))));
    return;
  }
  // barcode reader: also ready right away on a weak signal
  if (/\/scan-\w+\.js$/.test(path) && search.startsWith("?v=")) {
    e.respondWith(caches.match(e.request.url).then(hit => hit || fetch(e.request.url)));
    return;
  }
  // network first so updates arrive, cache fallback so it works offline
  e.respondWith(
    fetch(e.request.url, { cache: "no-cache", credentials: "same-origin" }).then(res => {
      if (!res.ok) throw new Error("bad status");
      const copy = res.clone();
      caches.open(CACHE).then(c => c.put(e.request, copy));
      return res;
    }).catch(() => caches.match(e.request).then(r => r || caches.match(path.includes("/partner/") ? "./partner/index.html" : "./index.html")))
  );
});

// phone notifications for new buys and sales
self.addEventListener("push", e => {
  let d = {};
  try { d = e.data ? e.data.json() : {}; } catch (x) { d = { title: "Repack Ledger", body: e.data ? e.data.text() : "" }; }
  e.waitUntil(self.registration.showNotification(d.title || "Repack Ledger", {
    body: d.body || "", tag: d.tag || undefined, icon: "icon-192.png", badge: "icon-192.png", data: { url: openUrl(d.url, d.tag) }
  }));
});
// where a tap on a notification lands: chats open the conversation, claim updates the right tab
function openUrl(url, tag) {
  url = url || "./";
  const k = (String(tag || "").match(/^consign-([a-z]+)/) || [])[1];
  if (url === "partner/" && k) {
    const go = { submitted: "review", approved: "items", denied: "items", qc: "items", locked: "items", paid: "home" }[k];
    if (go) url = "partner/?go=" + go;
  }
  return url;
}
self.addEventListener("notificationclick", e => {
  e.notification.close();
  const url = new URL((e.notification.data && e.notification.data.url) || "./", self.registration.scope).href;
  e.waitUntil(self.clients.matchAll({ type: "window", includeUncontrolled: true }).then(list => {
    const mine = list.filter(c => c.url.startsWith(self.registration.scope));
    // an open app window is reused: told where to go, or sent there when it's the other app
    const same = mine.find(c => new URL(c.url).pathname === new URL(url).pathname) || mine[0];
    if (same) {
      return same.focus().then(c => {
        if (new URL(same.url).pathname === new URL(url).pathname) (c || same).postMessage({ type: "open", url });
        else if ((c || same).navigate) return (c || same).navigate(url);
        else (c || same).postMessage({ type: "open", url });
      }).catch(() => self.clients.openWindow(url));
    }
    return self.clients.openWindow(url);
  }));
});
