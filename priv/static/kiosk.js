// Kiosk mode for the Tap List: taplist.html?kiosk=1
// For a screen by the taps (an old phone or tablet): no menus, the mouse
// pointer hidden when idle, a full-screen button, the screen kept awake where
// the browser allows it, and a reload after a server update and once a day.
(function () {
  const params = new URLSearchParams(location.search);
  if (!['1', 'true', 'yes'].includes((params.get('kiosk') || '').toLowerCase())) return;

  document.documentElement.classList.add('kiosk');

  const style = document.createElement('style');
  style.textContent = `
    .kiosk .header-nav { display: none !important; }
    .kiosk.kiosk-idle, .kiosk.kiosk-idle * { cursor: none !important; }
    .kiosk-fullscreen-btn { position: fixed; right: 1rem; bottom: 1rem; z-index: 9000;
      background: rgba(31, 41, 55, 0.85); color: #fef3c7; border: 1px solid rgba(245, 158, 11, 0.5);
      border-radius: 8px; padding: 0.5rem 0.9rem; font: 600 0.9rem -apple-system, BlinkMacSystemFont, sans-serif;
      cursor: pointer; transition: opacity 0.3s; }
    .kiosk.kiosk-idle .kiosk-fullscreen-btn { opacity: 0; pointer-events: none; }
  `;
  document.head.appendChild(style);

  // Hide the pointer (and the full-screen button) after 3 s without input.
  let idleTimer;
  const wake = () => {
    document.documentElement.classList.remove('kiosk-idle');
    clearTimeout(idleTimer);
    idleTimer = setTimeout(() => document.documentElement.classList.add('kiosk-idle'), 3000);
  };
  ['mousemove', 'touchstart', 'keydown'].forEach(ev => document.addEventListener(ev, wake, { passive: true }));
  wake();

  // Full-screen button, hidden while full screen (or when unsupported).
  const root = document.documentElement;
  if (root.requestFullscreen) {
    const btn = document.createElement('button');
    btn.className = 'kiosk-fullscreen-btn';
    btn.textContent = '⛶ Full screen';
    btn.addEventListener('click', () => root.requestFullscreen().catch(() => {}));
    const update = () => { btn.style.display = document.fullscreenElement ? 'none' : ''; };
    document.addEventListener('fullscreenchange', update);
    const attach = () => { document.body.appendChild(btn); update(); };
    if (document.body) attach(); else document.addEventListener('DOMContentLoaded', attach);
  }

  // Keep the screen on. The Wake Lock API only exists in secure contexts
  // (https or localhost); elsewhere set the device itself to stay awake.
  async function keepAwake() {
    try {
      if ('wakeLock' in navigator && document.visibilityState === 'visible') {
        await navigator.wakeLock.request('screen');
      }
    } catch (_) {}
  }
  keepAwake();
  document.addEventListener('visibilitychange', keepAwake);

  // Reload after a server update (new version) — checked every 5 minutes.
  let version = null;
  async function checkVersion() {
    try {
      const { version: current } = await fetch('/api/alive', { cache: 'no-store' }).then(r => r.json());
      if (version && current && current !== version) location.reload();
      version = current || version;
    } catch (_) {}
  }
  checkVersion();
  setInterval(checkVersion, 5 * 60 * 1000);

  // …and once a day at 04:00, so a long-running display never goes stale.
  const next = new Date();
  next.setHours(4, 0, 0, 0);
  if (next <= new Date()) next.setDate(next.getDate() + 1);
  setTimeout(() => location.reload(), next - new Date());
})();
