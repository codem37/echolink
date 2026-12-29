(function () {
  const MANAGE_TOKEN_KEY = 'echolink_webpush_manage_token';

  const installGuide = document.getElementById('install-guide');
  const setupPanel = document.getElementById('setup-panel');
  const connectedPanel = document.getElementById('connected-panel');
  const codeInput = document.getElementById('pair-code');
  const enableBtn = document.getElementById('enable-btn');
  const testBtn = document.getElementById('test-btn');
  const disconnectBtn = document.getElementById('disconnect-btn');
  const statusBox = document.getElementById('status-box');

  function setStatus(text, kind) {
    if (!text) {
      statusBox.className = 'status hidden';
      statusBox.textContent = '';
      return;
    }
    statusBox.textContent = text;
    statusBox.className = 'status ' + (kind || '');
  }

  function urlBase64ToUint8Array(base64String) {
    const padding = '='.repeat((4 - (base64String.length % 4)) % 4);
    const base64 = (base64String + padding).replace(/-/g, '+').replace(/_/g, '/');
    const raw = window.atob(base64);
    const out = new Uint8Array(raw.length);
    for (let i = 0; i < raw.length; i++) {
      out[i] = raw.charCodeAt(i);
    }
    return out;
  }

  function isIosSafariBrowserTab() {
    const ua = navigator.userAgent || '';
    const isIos = /iPad|iPhone|iPod/.test(ua) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
    const isStandalone = window.matchMedia('(display-mode: standalone)').matches || navigator.standalone === true;
    return isIos && !isStandalone;
  }

  function renderPanels() {
    if (isIosSafariBrowserTab()) {
      installGuide.classList.remove('hidden');
      setupPanel.classList.add('hidden');
      connectedPanel.classList.add('hidden');
      return;
    }
    installGuide.classList.add('hidden');
    const token = localStorage.getItem(MANAGE_TOKEN_KEY);
    if (token) {
      setupPanel.classList.add('hidden');
      connectedPanel.classList.remove('hidden');
    } else {
      setupPanel.classList.remove('hidden');
      connectedPanel.classList.add('hidden');
    }
  }

  const params = new URLSearchParams(window.location.search);
  const prefill = (params.get('code') || '').trim().toUpperCase();
  if (prefill) {
    codeInput.value = prefill.slice(0, 8);
  }

  async function subscribeViaBrowserPush(vapidPublicKey) {
    const applicationServerKey = urlBase64ToUint8Array(vapidPublicKey);
    if (window.pushManager && typeof window.pushManager.subscribe === 'function') {
      return window.pushManager.subscribe({
        userVisibleOnly: true,
        applicationServerKey,
      });
    }
    if (!('serviceWorker' in navigator)) {
      throw new Error('Service Worker and Push API are not supported in this browser.');
    }
    const reg = await navigator.serviceWorker.register('/push/sw.js', { scope: '/push/' });
    await navigator.serviceWorker.ready;
    return reg.pushManager.subscribe({
      userVisibleOnly: true,
      applicationServerKey,
    });
  }

  enableBtn.addEventListener('click', async () => {
    const code = (codeInput.value || '').trim().toUpperCase();
    if (code.length !== 8) {
      setStatus('Enter the 8-character pairing code from EchoLink.', 'err');
      return;
    }
    enableBtn.disabled = true;
    setStatus('Requesting notification permission...', '');
    try {
      if (typeof Notification !== 'undefined' && Notification.permission === 'default') {
        const perm = await Notification.requestPermission();
        if (perm !== 'granted') {
          throw new Error('Notification permission was not granted.');
        }
      }
      const cfgRes = await fetch('/webpush/config');
      const cfg = await cfgRes.json();
      if (!cfgRes.ok || !cfg.enabled || !cfg.vapidPublicKey) {
        throw new Error('Web Push is not configured on the server yet.');
      }
      const sub = await subscribeViaBrowserPush(cfg.vapidPublicKey);
      const subJson = typeof sub.toJSON === 'function' ? sub.toJSON() : sub;
      const res = await fetch('/webpush/subscribe', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ code, subscription: subJson }),
      });
      const data = await res.json();
      if (!res.ok || !data.ok || !data.manageToken) {
        throw new Error(data.error || 'Failed to link Web Push subscription.');
      }
      localStorage.setItem(MANAGE_TOKEN_KEY, data.manageToken);
      setStatus('Web Push enabled.', 'ok');
      renderPanels();
    } catch (err) {
      setStatus(err && err.message ? err.message : 'Setup failed.', 'err');
    } finally {
      enableBtn.disabled = false;
    }
  });

  testBtn.addEventListener('click', async () => {
    const manageToken = localStorage.getItem(MANAGE_TOKEN_KEY);
    if (!manageToken) return;
    testBtn.disabled = true;
    setStatus('Sending test alert...', '');
    try {
      const res = await fetch('/webpush/test', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: 'Bearer ' + manageToken,
        },
      });
      const data = await res.json();
      if (!res.ok || !data.sent) {
        throw new Error(data.error || data.reason || 'Test alert failed.');
      }
      setStatus('Test alert sent.', 'ok');
    } catch (err) {
      setStatus(err && err.message ? err.message : 'Test failed.', 'err');
    } finally {
      testBtn.disabled = false;
    }
  });

  disconnectBtn.addEventListener('click', async () => {
    const manageToken = localStorage.getItem(MANAGE_TOKEN_KEY);
    disconnectBtn.disabled = true;
    try {
      if (manageToken) {
        await fetch('/webpush/unsubscribe', {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            Authorization: 'Bearer ' + manageToken,
          },
        });
      }
    } finally {
      localStorage.removeItem(MANAGE_TOKEN_KEY);
      disconnectBtn.disabled = false;
      setStatus('Disconnected.', '');
      renderPanels();
    }
  });

  renderPanels();
})();
