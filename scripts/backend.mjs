// The real calorie_tracker server on a throwaway database with invented data, for the simulators and the
// contract tests. Never the live server.
//
//   node scripts/backend.mjs [--port 8790]
//
// Port:   what the app talks to. Everything passes through here so it can be switched off.
// Port+1: controls for tests: GET /pair (a new pairing link), /entries, /weights, /down, /up, /status
import { spawn } from 'node:child_process';
import http from 'node:http';
import path from 'node:path';
import { createRequire } from 'node:module';
import { pathToFileURL } from 'node:url';
import { startPostgres } from './postgres.mjs';
import { ensureUpstream } from './upstream.mjs';

export async function startBackend(port = 8790) {
  const root = ensureUpstream();
  const pg = await startPostgres(port + 3);
  const inner = port + 2;
  const from = (p) => import(pathToFileURL(path.join(root, p)).href);
  const postgres = (await import(pathToFileURL(createRequire(path.join(root, 'apps/api/package.json')).resolve('postgres')).href)).default;
  const admin = postgres(pg.url('postgres'), { max: 1, onnotice: () => {} });
  for (let i = 0; ; i++) {
    // The port opens a moment before it takes connections.
    try { await admin.unsafe('create database body'); break; } catch (err) { if (err.code !== '57P03' || i > 50) throw err; }
    await new Promise((r) => setTimeout(r, 200));
  }
  await admin.end();
  const { runMigrations } = await from('apps/api/src/db/migrate.ts');
  await runMigrations(pg.url('body'));

  const server = spawn(process.execPath, ['src/index.ts'], {
    cwd: path.join(root, 'apps/api'),
    env: {
      PATH: process.env.PATH, SystemRoot: process.env.SystemRoot, TEMP: process.env.TEMP,
      DATABASE_URL: pg.url('body'), SESSION_SECRET: 'test-only-session-secret-0123456789', INVITE_BOOTSTRAP_CODE: 'test-invite',
      TZ: 'America/Chicago', NATIVE_ENABLED: 'true', PORT: String(inner), HOST: '127.0.0.1', PUBLIC_URL: `http://127.0.0.1:${port}`, NODE_ENV: 'test',
    },
    stdio: ['ignore', process.env.BACKEND_LOG ? 'inherit' : 'ignore', 'inherit'],
  });
  process.on('exit', () => server.kill());
  const base = `http://127.0.0.1:${inner}`;
  for (let i = 0; ; i++) {
    if (await fetch(`${base}/api/health`).then((r) => r.ok, () => false)) break;
    if (i > 150 || server.exitCode !== null) throw new Error('The server did not start');
    await new Promise((r) => setTimeout(r, 200));
  }

  let cookie = '';
  const web = async (method, url, body) => {
    const res = await fetch(`${base}/api${url}`, {
      method, headers: { cookie, ...(body ? { 'content-type': 'application/json' } : {}) }, body: body && JSON.stringify(body),
    });
    if (res.headers.get('set-cookie')) cookie = res.headers.get('set-cookie').split(';')[0];
    const text = await res.text();
    if (!res.ok) throw new Error(`${method} ${url}: ${res.status} ${text}`);
    return text ? JSON.parse(text) : null;
  };
  await web('POST', '/auth/register', { email: 'test@example.invalid', password: 'test-only-password', displayName: 'Test', inviteCode: 'test-invite' });
  const oats = await seed(web, await from('packages/shared/src/index.ts'));
  let extra;

  let down = false;
  const proxy = http.createServer((req, res) => {
    if (down) return req.socket.destroy();
    const upstream = http.request({ host: '127.0.0.1', port: inner, path: req.url, method: req.method, headers: req.headers }, (r) => {
      res.writeHead(r.statusCode, r.headers);
      r.pipe(res);
    });
    upstream.on('error', () => res.destroy());
    req.pipe(upstream);
  });
  const day = () => new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Chicago' }).format(new Date());
  const today = () => web('GET', `/log?date=${day()}`);
  const controls = {
    '/pair': async () => (await web('POST', '/native/pairings', {})).link,
    // The same food logged, changed and deleted from "somewhere else", as the web app or an AI would.
    '/log': async () => (extra = (await web('POST', '/log', { foodId: oats, grams: 10, loggedOn: day(), slotId: (await web('GET', '/meal-slots'))[0].id })).id),
    '/edit': async () => { await web('PATCH', `/log/${extra}`, { grams: 20 }); return 'edited'; },
    '/remove': async () => { await web('DELETE', `/log/${extra}`); return 'removed'; },
    '/entries': async () => (await today()).slots.flatMap((s) => s.entries.map((e) => ({ food: e.food.name, grams: e.grams, status: e.status, slot: s.name }))),
    '/weights': async () => web('GET', '/weights?from=2020-01-01&to=2099-01-01&all=true'),
    '/down': async () => { down = true; proxy.closeAllConnections(); return 'down'; },
    '/up': async () => { down = false; return 'up'; },
    '/status': async () => ({ down }),
  };
  const control = http.createServer(async (req, res) => {
    const handler = controls[new URL(req.url, 'http://x').pathname];
    try {
      const answer = handler ? await handler() : null;
      res.writeHead(handler ? 200 : 404, { 'content-type': typeof answer === 'string' ? 'text/plain' : 'application/json' });
      res.end(typeof answer === 'string' ? answer : JSON.stringify(answer));
    } catch (err) {
      res.writeHead(500).end(String(err));
    }
  });
  await Promise.all([[proxy, port], [control, port + 1]].map(([s, p]) => new Promise((r) => s.listen(p, '127.0.0.1', r))));
  return {
    url: `http://127.0.0.1:${port}`, web, controls, database: pg.url('body'), from,
    async stop() {
      proxy.closeAllConnections();
      proxy.close();
      control.close();
      server.kill();
      await pg.stop();
    },
  };
}

/** Invented foods and a fortnight of invented weights. */
async function seed(web, { toDateKey, addDays }) {
  await web('PUT', '/goals', {
    targets: {
      kcal: { kind: 'range', min: 2400, amount: 2800 }, proteinG: { kind: 'target', amount: 180 },
      fatG: { kind: 'limit', amount: 75 }, netCarbsG: { kind: 'limit', amount: 350 },
    },
  });
  const slots = await web('GET', '/meal-slots');
  // Eaten food goes to Apple Health only once its meal's time has come. This way tests can run at any hour.
  await web('PATCH', `/meal-slots/${slots[0].id}`, { defaultTime: '00:01' });
  const food = (name, kcal100g, protein100g, fat100g, carbs100g, fiber100g) =>
    web('POST', '/foods', { name, kcal100g, protein100g, fat100g, carbs100g, fiber100g });
  const foods = [
    await food('Test oats', 380, 13, 7, 60, 10),
    await food('Test yogurt', 60, 10, 0.4, 4, 0),
    await food('Test chicken', 165, 31, 3.6, 0, 0),
    await food('Test rice', 130, 2.7, 0.3, 28, 0.4),
    await food('Test banana', 89, 1.1, 0.3, 23, 2.6),
  ];
  const today = toDateKey();
  const yesterday = addDays(today, -1);
  const log = (loggedOn, slot, i, grams, status = 'eaten') =>
    web('POST', '/log', { foodId: foods[i].id, grams, slotId: slots[slot].id, loggedOn, status });
  for (const [slot, i, grams] of [[0, 0, 80], [0, 1, 250], [1, 2, 220], [1, 3, 300], [2, 4, 120], [3, 2, 250], [3, 3, 250]]) {
    await log(yesterday, slot, i, grams);
  }
  await log(today, 0, 0, 80);
  await log(today, 0, 1, 250);
  await log(today, 3, 2, 250, 'planned');
  await log(today, 3, 3, 250, 'planned');
  for (let i = 14; i >= 1; i--) {
    await web('POST', '/weights', { measuredOn: addDays(today, -i), weightKg: Math.round((78 + Math.sin(i) * 0.3) * 100) / 100 });
  }
  return foods[0].id;
}

if (process.argv[1] === import.meta.filename) {
  const at = process.argv.indexOf('--port');
  const backend = await startBackend(at > 0 ? Number(process.argv[at + 1]) : 8790);
  console.log(`Ready at ${backend.url}`);
  const stop = async () => { await backend.stop(); process.exit(0); };
  process.on('SIGINT', stop);
  process.on('SIGTERM', stop);
}
