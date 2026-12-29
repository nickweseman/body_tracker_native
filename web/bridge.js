// Loaded before the web app. The web app itself is unchanged; this connects it to the iPhone app:
// - /api/... requests go through native code, which adds the pairing token (iOS keeps it, this page never sees it);
// - window.BodyTrackerNative is what the web app's native screens use (apps/web/src/lib/native.ts).
// `__bodyBoot` is set by WebScreen.swift before any page script runs.
(() => {
  const boot = window.__bodyBoot || {};
  const plugin = window.Capacitor?.Plugins?.BodyTracker;
  if (!plugin) return;
  // The files are already on the phone; an old copy of them must never win.
  if (window.Navigator) delete window.Navigator.prototype.serviceWorker;

  // ---- requests

  const webFetch = window.fetch.bind(window);
  const bytes = (base64) => Uint8Array.from(atob(base64), (c) => c.charCodeAt(0));
  let nextRequest = 1;

  window.fetch = async (input, init = {}) => {
    const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url;
    const path = url.startsWith('/api/') ? url : url.startsWith(`${location.origin}/api/`) ? url.slice(location.origin.length) : null;
    if (!path) return webFetch(input, init);
    const { signal, method = 'GET', body } = init;
    signal?.throwIfAborted();
    if (body !== undefined && body !== null && typeof body !== 'string') throw new TypeError('Only text can be sent from here');
    const id = nextRequest++;
    const answer = plugin.http({ id, method, path, ...(typeof body === 'string' ? { body } : {}) });
    const { status, type, disposition, text, base64 } = await (signal
      ? new Promise((resolve, reject) => {
          signal.addEventListener('abort', () => {
            void plugin.cancel({ id });
            reject(signal.reason);
          }, { once: true });
          answer.then(resolve, reject);
        })
      : answer
    ).catch((err) => {
      if (signal?.aborted) throw signal.reason;
      throw new TypeError(err?.message || 'Load failed');
    });
    const headers = { 'content-type': type || 'application/json' };
    if (disposition) headers['content-disposition'] = disposition;
    // Not paired any more: the app is already showing its pairing screen over this. The web app would show its
    // password form for a 401, which cannot work here.
    if (status === 401) return Response.json({ error: 'This iPhone is not paired any more.' }, { status: 503 });
    const empty = status === 204 || status === 304;
    return new Response(empty ? null : base64 !== undefined ? bytes(base64) : text, { status, headers });
  };

  // ---- pictures: <img src="/api/foods/…/photo"> cannot carry a token, so they get an address that native code answers

  const picture = (value) => (typeof value === 'string' && value.startsWith('/api/') ? `btimage://server${value}` : value);
  const setAttribute = Element.prototype.setAttribute;
  Element.prototype.setAttribute = function (name, value) {
    return setAttribute.call(this, name, name === 'src' && this instanceof HTMLImageElement ? picture(value) : value);
  };
  const src = Object.getOwnPropertyDescriptor(HTMLImageElement.prototype, 'src');
  Object.defineProperty(HTMLImageElement.prototype, 'src', { ...src, set(value) { src.set.call(this, picture(value)); } });

  // ---- downloads: a web view has none, so exports open the share sheet

  const click = HTMLAnchorElement.prototype.click;
  HTMLAnchorElement.prototype.click = function () {
    if (!this.download || !this.href.startsWith('blob:')) return click.call(this);
    const name = this.download;
    void webFetch(this.href).then((r) => r.blob()).then((blob) => {
      const reader = new FileReader();
      reader.onload = () => void plugin.share({ name, base64: String(reader.result).split(',')[1] });
      reader.readAsDataURL(blob);
    });
  };

  // ---- the app's own parts

  const scaleListeners = new Set();
  const statusListeners = new Set();
  let status = boot.status ?? null;
  let onCode = () => {};
  void plugin.addListener('food', (event) => scaleListeners.forEach((fn) => fn(event)));
  void plugin.addListener('code', ({ code }) => onCode(code));
  void plugin.addListener('status', (next) => {
    if (JSON.stringify(next) === JSON.stringify(status)) return;
    status = next; // a new object only when something changed
    statusListeners.forEach((fn) => fn());
  });
  // Something was logged outside these screens (widget, Watch, scale): read it again.
  void plugin.addListener('changed', () => window.dispatchEvent(new Event('bodytracker:changed')));
  void plugin.addListener('go', ({ path }) => {
    history.pushState({}, '', path);
    window.dispatchEvent(new PopStateEvent('popstate', { state: {} }));
  });

  const listen = (set) => (fn) => {
    set.add(fn);
    return () => set.delete(fn);
  };

  window.BodyTrackerNative = {
    contract: 1,
    appVersion: boot.version || 'dev',
    foodScale: {
      start: () => plugin.foodScale({ on: true }),
      stop: () => plugin.foodScale({ on: false }),
      listen: listen(scaleListeners),
    },
    scan: async ({ continuous }, fn) => {
      onCode = fn;
      try {
        await plugin.scan({ continuous });
      } finally {
        onCode = () => {};
      }
    },
    open: (screen) => void plugin.open({ screen }),
    sharedPhoto: async () => {
      const { base64 } = await plugin.sharedPhoto();
      return base64 ? new File([bytes(base64)], 'shared.jpg', { type: 'image/jpeg' }) : null;
    },
    haptic: (kind) => void plugin.haptic({ kind }),
    status: () => status,
    onStatus: listen(statusListeners),
  };
})();
