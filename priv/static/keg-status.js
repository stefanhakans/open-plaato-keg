// Offline badges: marks the card of any keg that has stopped sending data
// ("Offline · last seen 17:26"). Works on every page whose keg cards carry a
// data-keg-id attribute (Kegs page, Tap List). Always on, no setting needed.
(function () {
  if (window.opkKegStatus) return;

  // A keg counts as offline when it isn't connected and hasn't sent anything
  // (heartbeats included) for this long; short reconnects don't flash a badge.
  const OFFLINE_AFTER_MS = 90 * 1000;
  const POLL_MS = 30 * 1000;

  const style = document.createElement('style');
  style.textContent = `
    .opk-keg-offline { outline: 2px solid rgba(239, 68, 68, 0.75); outline-offset: -2px; }
    .opk-offline-badge { position: absolute; top: 0.5rem; left: 50%; transform: translateX(-50%); z-index: 5;
      background: #b91c1c; color: #fff; border-radius: 999px; padding: 0.15rem 0.7rem;
      font: 600 0.72rem/1.4 -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;
      letter-spacing: 0.03em; white-space: nowrap; box-shadow: 0 2px 8px rgba(0, 0, 0, 0.35); pointer-events: none; }
  `;
  document.head.appendChild(style);

  let statusById = new Map();

  // 12/24-hour clock from System → General, like the Tap List clock. Until it
  // has loaded (or if it can't), the browser's own format is used.
  let hour12;
  fetch('/api/config/time-format')
    .then(r => r.json())
    .then(d => { hour12 = (d.time_format || '12h') !== '24h'; apply(); })
    .catch(() => {});

  function isOffline(status) {
    if (!status || status.connected) return false;
    const seen = status.last_seen ? Date.parse(status.last_seen) : NaN;
    return isNaN(seen) || Date.now() - seen > OFFLINE_AFTER_MS;
  }

  function lastSeenText(status) {
    const seen = status.last_seen ? new Date(status.last_seen) : null;
    if (!seen || isNaN(seen)) return 'Offline';
    const time = seen.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit', hour12 });
    const sameDay = seen.toDateString() === new Date().toDateString();
    const when = sameDay ? time : `${seen.toLocaleDateString([], { day: 'numeric', month: 'short' })} ${time}`;
    return `Offline · last seen ${when}`;
  }

  // Applies (or removes) the badge on every card; cheap and idempotent, so it
  // can run after each re-render of the cards.
  function apply() {
    document.querySelectorAll('[data-keg-id]').forEach(card => {
      const id = card.dataset.kegId;
      if (!id) return;
      const status = statusById.get(id);
      let badge = card.querySelector(':scope > .opk-offline-badge');

      if (isOffline(status)) {
        if (getComputedStyle(card).position === 'static') card.style.position = 'relative';
        card.classList.add('opk-keg-offline');
        if (!badge) {
          badge = document.createElement('div');
          badge.className = 'opk-offline-badge';
          card.prepend(badge);
        }
        const text = lastSeenText(status);
        if (badge.textContent !== text) badge.textContent = text;
      } else {
        card.classList.remove('opk-keg-offline');
        if (badge) badge.remove();
      }
    });
  }

  async function refresh() {
    try {
      const res = await fetch('/api/kegs/status', { cache: 'no-store' });
      if (!res.ok) return;
      const list = await res.json();
      statusById = new Map(list.map(s => [s.id, s]));
      apply();
    } catch (_) {}
  }

  // Cards are re-rendered on live updates; re-apply the badges afterwards.
  let pending = false;
  new MutationObserver(() => {
    if (pending) return;
    pending = true;
    requestAnimationFrame(() => { pending = false; apply(); });
  }).observe(document.documentElement, { childList: true, subtree: true });

  window.opkKegStatus = { refresh, isOffline };

  refresh();
  setInterval(refresh, POLL_MS);
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'visible') refresh();
  });
})();
