self.addEventListener('install', (event) => {
  event.waitUntil(self.skipWaiting());
});

self.addEventListener('activate', (event) => {
  event.waitUntil(self.clients.claim());
});

self.addEventListener('push', (event) => {
  let raw = {};
  if (event.data) {
    try {
      raw = event.data.json();
    } catch (_) {
      raw = { body: event.data.text() };
    }
  }
  const notif = raw && typeof raw.notification === 'object' && raw.notification !== null
    ? raw.notification
    : raw;
  const title = typeof notif.title === 'string' && notif.title ? notif.title : 'EchoLink';
  const body = typeof notif.body === 'string' && notif.body ? notif.body : 'Partner tone';
  const tag = typeof notif.tag === 'string' && notif.tag ? notif.tag : 'echolink-tone';
  const url = typeof notif.navigate === 'string' && notif.navigate ? notif.navigate : '/push/';

  event.waitUntil(
    self.registration.showNotification(title, {
      body,
      tag,
      icon: '/push/icon-192.png',
      badge: '/push/icon-192.png',
      data: { url },
    }),
  );
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  const targetUrl = (event.notification.data && event.notification.data.url) || '/push/';
  event.waitUntil(
    self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then((clients) => {
      for (const client of clients) {
        if (client.url.includes('/push/') && 'focus' in client) {
          return client.focus();
        }
      }
      if (self.clients.openWindow) {
        return self.clients.openWindow(targetUrl);
      }
      return undefined;
    }),
  );
});
