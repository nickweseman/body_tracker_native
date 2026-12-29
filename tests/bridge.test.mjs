// web/bridge.js against stand-ins for the browser and the native plugin.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import vm from 'node:vm';
import { nativeIndex } from '../scripts/build-web.mjs';

const source = readFileSync(path.join(import.meta.dirname, '../web/bridge.js'), 'utf8');

function page({ http, boot, noPlugin } = {}) {
  const calls = [];
  const events = {};
  const call = (name, answer) => (args) => { calls.push([name, args]); return Promise.resolve(answer?.(args)); };
  class Element { attributes = {}; setAttribute(n, v) { this.attributes[n] = v; } }
  class HTMLImageElement extends Element { get src() { return this.attributes.src; } set src(v) { this.attributes.src = v; } }
  class HTMLAnchorElement extends Element { click() { calls.push(['real click', this.href]); } }
  const window = Object.assign(new EventTarget(), {
    __bodyBoot: boot ?? { version: '0.1.0 (abc1234)', status: { scale: 'Armed', scaleOk: true, held: 0, waiting: 0, failed: 0 } },
    fetch: async (url) => new Response(`web ${url}`),
    Capacitor: noPlugin ? undefined : {
      Plugins: {
        BodyTracker: {
          addListener: async (name, fn) => { events[name] = fn; },
          http: (args) => { calls.push(['http', args]); return http(args); },
          cancel: call('cancel'), share: call('share'), open: call('open'), haptic: call('haptic'),
          sharedPhoto: call('sharedPhoto', () => ({ base64: btoa('jpeg') })), foodScale: call('foodScale'), scan: call('scan', () => new Promise((r) => setTimeout(r, 20))),
        },
      },
    },
  });
  class PopStateEvent extends Event {}
  class FileReader { readAsDataURL(blob) { blob.arrayBuffer().then((b) => { this.result = `data:;base64,${Buffer.from(b).toString('base64')}`; this.onload(); }); } }
  const pushed = [];
  vm.runInNewContext(source, {
    window, File, location: { origin: 'capacitor://localhost' }, Element, HTMLImageElement, HTMLAnchorElement, URL, Response, Event, PopStateEvent, FileReader,
    TypeError, Uint8Array, atob, history: { pushState: (_s, _t, p) => pushed.push(p) }, Set, JSON, Object, Promise, String,
  });
  return { window, calls, events, pushed, HTMLImageElement, HTMLAnchorElement };
}

const json = (status, body) => async () => ({ status, type: 'application/json; charset=utf-8', text: JSON.stringify(body) });

test('api requests go through native code, others do not', async () => {
  const { window, calls } = page({ http: json(200, { ok: 1 }) });
  const res = await window.fetch('/api/log', { method: 'POST', body: '{"a":1}', headers: { 'content-type': 'application/json' } });
  assert.deepEqual(await res.json(), { ok: 1 });
  assert.deepEqual({ ...calls[0][1] }, { id: 1, method: 'POST', path: '/api/log', body: '{"a":1}' });
  await window.fetch('capacitor://localhost/api/me');
  assert.equal(calls[1][1].path, '/api/me');
  assert.equal(await (await window.fetch('/assets/x.wasm')).text(), 'web /assets/x.wasm');
  assert.equal(calls.length, 2);
});

test('errors, empty answers and files keep their meaning', async () => {
  const refused = await page({ http: json(409, { error: 'No' }) }).window.fetch('/api/x');
  assert.equal(refused.status, 409);
  const empty = await page({ http: async () => ({ status: 204, text: '' }) }).window.fetch('/api/x', { method: 'DELETE' });
  assert.equal(empty.status, 204);
  const file = await page({
    http: async () => ({ status: 200, type: 'text/csv', disposition: 'attachment; filename="a.csv"', base64: btoa('a,b') }),
  }).window.fetch('/api/export/csv');
  assert.equal(file.headers.get('content-disposition'), 'attachment; filename="a.csv"');
  assert.equal(await file.text(), 'a,b');
});

test('no answer looks like a failed fetch, so the web app says it is offline and queues nothing', async () => {
  const { window, calls } = page({ http: () => Promise.reject({ message: 'The server cannot be reached' }) });
  await assert.rejects(window.fetch('/api/log', { method: 'POST', body: '{}' }), { name: 'TypeError', message: 'The server cannot be reached' });
  assert.equal(calls.length, 1);
});

test('a timeout or cancel stops the native request too', async () => {
  const { window, calls } = page({ http: () => new Promise(() => {}) });
  const stop = new AbortController();
  const waiting = window.fetch('/api/slow', { signal: stop.signal });
  stop.abort(new DOMException('late', 'TimeoutError'));
  await assert.rejects(waiting, { name: 'TimeoutError' });
  assert.deepEqual({ ...calls.at(-1)[1] }, { id: 1 });
  await assert.rejects(window.fetch('/api/slow', { signal: AbortSignal.abort() }), { name: 'AbortError' });
});

test('a disconnected phone never shows the password form', async () => {
  const res = await page({ http: json(401, { error: 'Unauthorized' }) }).window.fetch('/api/auth/me');
  assert.equal(res.status, 503);
  assert.match((await res.json()).error, /not paired/);
});

test('food pictures are fetched by native code', () => {
  const { HTMLImageElement } = page();
  const img = new HTMLImageElement();
  img.setAttribute('src', '/api/foods/1/photo?v=2');
  assert.equal(img.src, 'btimage://server/api/foods/1/photo?v=2');
  img.src = '/api/foods/icon-proxy?url=x';
  assert.equal(img.src, 'btimage://server/api/foods/icon-proxy?url=x');
  img.setAttribute('src', 'data:image/png;base64,AA');
  assert.equal(img.src, 'data:image/png;base64,AA');
  img.setAttribute('alt', '/api/x');
  assert.equal(img.attributes.alt, '/api/x');
});

test('exports open the share sheet', async () => {
  const { HTMLAnchorElement, calls, window } = page();
  const a = new HTMLAnchorElement();
  Object.assign(a, { href: 'blob:1', download: 'export.json' });
  a.click();
  await new Promise((r) => setTimeout(r, 30));
  assert.deepEqual({ ...calls[0][1] }, { name: 'export.json', base64: btoa('web blob:1') });
  const plain = new HTMLAnchorElement();
  plain.href = 'https://platform.fatsecret.com';
  plain.click();
  assert.equal(calls[1][0], 'real click');
  assert.ok(window.BodyTrackerNative);
});

test('the contract the web app expects', async () => {
  const { window, calls, events, pushed } = page();
  const native = window.BodyTrackerNative;
  assert.equal(native.contract, 1);
  assert.equal(native.appVersion, '0.1.0 (abc1234)');

  const first = native.status();
  let changes = 0;
  const stop = native.onStatus(() => changes++);
  events.status({ ...first });
  assert.equal(native.status(), first, 'the same object until something changes');
  events.status({ ...first, held: 1 });
  assert.equal(native.status().held, 1);
  stop();
  events.status({ ...first, held: 2 });
  assert.equal(changes, 1);

  const seen = [];
  const unlisten = native.foodScale.listen((e) => seen.push(e));
  await native.foodScale.start();
  events.food({ kind: 'state', status: 'connected' });
  unlisten();
  events.food({ kind: 'state', status: 'disconnected' });
  await native.foodScale.stop();
  assert.equal(seen.length, 1);
  assert.deepEqual(calls.filter((c) => c[0] === 'foodScale').map((c) => c[1].on), [true, false]);

  const codes = [];
  const scanning = native.scan({ continuous: true }, (c) => codes.push(c));
  events.code({ code: '012345678905' });
  await scanning;
  events.code({ code: 'after closing' });
  assert.deepEqual(codes, ['012345678905']);

  const photo = await native.sharedPhoto();
  assert.equal(photo.type, 'image/jpeg');
  assert.equal(await photo.text(), 'jpeg');

  let changed = 0;
  window.addEventListener('bodytracker:changed', () => changed++);
  events.changed({});
  events.go({ path: '/add' });
  assert.equal(changed, 1);
  assert.deepEqual(pushed, ['/add']);
});

test('in a browser nothing changes', () => {
  assert.equal(page({ noPlugin: true }).window.BodyTrackerNative, undefined);
});

test('the page loses its service worker and gains the bridge first', () => {
  const html = '<head><link rel="manifest" href="/m"><script id="vite-plugin-pwa:register-sw" src="/registerSW.js"></script><script type="module" src="/assets/a.js"></script></head><div id="root"></div>';
  const out = nativeIndex(html);
  assert.ok(out.indexOf('/bridge.js') < out.indexOf('/assets/a.js'));
  assert.doesNotMatch(out, /manifest|registerSW/);
  assert.throws(() => nativeIndex('<script>navigator.serviceWorker.register()</script><div id="root">'));
});
