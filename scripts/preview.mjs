// Shows build/public in a desktop browser with a stand-in for the iPhone app, against the test backend.
// A development aid: nothing here is in the app, and it proves nothing about iOS.
import { existsSync, readFileSync } from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { startBackend } from './backend.mjs';

const fake = `
  const events = {};
  const emit = (name, data) => (events[name] || []).forEach((fn) => fn(data));
  window.fakeApp = { emit, calls: [] };
  const log = (name, answer) => async (args) => { fakeApp.calls.push([name, args]); return answer?.(args); };
  window.__bodyBoot = { version: 'preview', status: { scale: 'Capture may be off', scaleOk: false, held: 1, waiting: 2, failed: 0 } };
  const direct = window.fetch.bind(window);
  window.Capacitor = { Plugins: { BodyTracker: {
    addListener: async (name, fn) => { (events[name] ||= []).push(fn); },
    http: async ({ method, path, body }) => {
      const r = await direct('/native-http' + path, { method, body, headers: body ? { 'content-type': 'application/json' } : {} });
      return { status: r.status, type: r.headers.get('content-type'), text: await r.text() };
    },
    cancel: log('cancel'), sharedPhoto: log('sharedPhoto', () => ({ base64: fakeApp.photo })), share: log('share'), open: log('open'), haptic: log('haptic'), scan: log('scan'),
    foodScale: log('foodScale', ({ on }) => on && setTimeout(() => {
      emit('food', { kind: 'state', status: 'connected', name: 'Etekcity Nutrition Scale' });
      emit('food', { kind: 'measurement', measurement: { raw: 1425, value: 142.5, unitCode: 0, unit: 'g', grams: 142.5, settled: true } });
    }, 100)),
  } } };`;

const root = path.resolve(import.meta.dirname, '../build/public');
const types = { js: 'text/javascript', css: 'text/css', html: 'text/html', png: 'image/png', svg: 'image/svg+xml', wasm: 'application/wasm' };
const backend = await startBackend(Number(process.env.BACKEND_PORT ?? 8790));
const code = (await backend.controls['/pair']()).split('#pair=')[1];
const { uiToken } = await (await fetch(`${backend.url}/v1/native/pair`, {
  method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ code, deviceName: 'Preview' }),
})).json();

const port = Number(process.env.PORT ?? 8800);
http.createServer(async (req, res) => {
  if (req.url.startsWith('/native-http/api/')) {
    const chunks = [];
    for await (const c of req) chunks.push(c);
    const r = await fetch(backend.url + req.url.replace('/native-http/api/', '/v1/native/api/'), {
      method: req.method, headers: { authorization: `Bearer ${uiToken}`, ...(chunks.length ? { 'content-type': 'application/json' } : {}) },
      body: chunks.length ? Buffer.concat(chunks) : undefined,
    });
    res.writeHead(r.status, { 'content-type': r.headers.get('content-type') ?? 'application/json' });
    return res.end(Buffer.from(await r.arrayBuffer()));
  }
  let file = path.join(root, new URL(req.url, 'http://x').pathname);
  if (!file.startsWith(root) || !path.extname(file) || !existsSync(file)) file = path.join(root, 'index.html');
  let body = readFileSync(file);
  if (file.endsWith('index.html')) body = String(body).replace('<script src="/bridge.js">', `<script>${fake}</script><script src="/bridge.js">`);
  res.writeHead(200, { 'content-type': types[path.extname(file).slice(1)] ?? 'application/octet-stream', 'cache-control': 'no-store' }).end(body);
}).listen(port, '127.0.0.1', () => console.log(`Preview at http://127.0.0.1:${port}`));
