// Pop-up notifications (e.g. "Cheers! 0.33 L poured") pushed by the server
// over the WebSocket. Turned on per kind in System → Notifications.
//
// Shown as an in-page pop-up while the page is open. Where the browser allows
// system notifications (secure contexts only, e.g. http://localhost on the
// server's own computer) and permission was granted, a system notification is
// also shown while the page is in the background.
(function () {
  if (window.opkNotifications) return;

  const style = document.createElement('style');
  style.textContent = `
    .opk-notifications { position: fixed; top: 1rem; right: 1rem; z-index: 10000;
      display: flex; flex-direction: column; gap: 0.6rem; max-width: min(24rem, calc(100vw - 2rem)); }
    .opk-notification { background: #1f2937; color: #fef3c7; border: 1px solid rgba(245, 158, 11, 0.45);
      border-left: 5px solid #f59e0b; border-radius: 10px; padding: 0.8rem 1rem;
      box-shadow: 0 10px 30px rgba(0, 0, 0, 0.45); cursor: pointer;
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;
      animation: opk-in 0.25s ease-out; transition: opacity 0.4s ease, transform 0.4s ease; }
    .opk-notification.is-leaving { opacity: 0; transform: translateX(1rem); }
    .opk-notification-title { font-weight: 700; color: #fbbf24; margin-bottom: 0.2rem; }
    .opk-notification-text { font-size: 0.95rem; line-height: 1.35; }
    @keyframes opk-in { from { opacity: 0; transform: translateY(-0.6rem); } to { opacity: 1; transform: none; } }
  `;
  document.head.appendChild(style);

  let container = null;

  function show(notification) {
    if (!container) {
      container = document.createElement('div');
      container.className = 'opk-notifications';
      container.setAttribute('role', 'status');
      container.setAttribute('aria-live', 'polite');
      document.body.appendChild(container);
    }

    // textContent only: notification text can contain beer and tap names.
    const el = document.createElement('div');
    el.className = 'opk-notification';
    const title = document.createElement('div');
    title.className = 'opk-notification-title';
    title.textContent = notification.title || 'Open Plaato';
    const text = document.createElement('div');
    text.className = 'opk-notification-text';
    text.textContent = notification.text || '';
    el.append(title, text);

    const dismiss = () => {
      el.classList.add('is-leaving');
      setTimeout(() => el.remove(), 400);
    };
    // A notification can link somewhere (a validated same-site path).
    if (typeof notification.href === 'string' && notification.href.startsWith('/')) {
      el.addEventListener('click', () => { location.href = notification.href; });
    } else {
      el.addEventListener('click', dismiss);
    }
    setTimeout(dismiss, 10000);
    container.prepend(el);

    if (document.hidden && systemNotificationsAllowed()) {
      try { new Notification(notification.title || 'Open Plaato', { body: notification.text || '' }); } catch (_) {}
    }
  }

  function systemNotificationsSupported() {
    return 'Notification' in window && window.isSecureContext;
  }

  function systemNotificationsAllowed() {
    return systemNotificationsSupported() && Notification.permission === 'granted';
  }

  function connect() {
    const ws = new WebSocket(`${location.protocol === 'https:' ? 'wss' : 'ws'}://${location.host}/ws`);
    ws.addEventListener('message', event => {
      try {
        const msg = JSON.parse(event.data);
        if (msg.type === 'notification' && msg.notification) show(msg.notification);
      } catch (_) {}
    });
    ws.addEventListener('close', () => setTimeout(connect, 5000));
    ws.addEventListener('error', () => ws.close());
  }

  // "New version available": once per version and browser, on any page but the
  // System page itself (which shows it in full). Needs the setting on.
  async function announceUpdate() {
    if (location.pathname.endsWith('/system.html')) return;
    try {
      const st = await fetch('/api/update/status').then(r => r.json());
      if (!st.available || !st.notify || !st.latest) return;
      let seen = null;
      try { seen = localStorage.getItem('opk-update-announced'); } catch (_) {}
      if (seen === st.latest) return;
      try { localStorage.setItem('opk-update-announced', st.latest); } catch (_) {}
      show({
        title: 'New version available',
        text: `v${st.latest} is available (this server runs v${st.current}). Open System → Server Update.`,
        href: '/system.html#update',
      });
    } catch (_) {}
  }

  window.opkNotifications = {
    show,
    systemNotificationsSupported,
    systemNotificationsAllowed,
    requestSystemPermission: () =>
      systemNotificationsSupported() ? Notification.requestPermission() : Promise.resolve('unsupported'),
  };

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', () => { connect(); announceUpdate(); });
  } else {
    connect();
    announceUpdate();
  }
})();
