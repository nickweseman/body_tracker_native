// What the iPhone app relies on, against the real server code at the pinned commit. The server's own rules are
// tested in calorie_tracker (apps/api/test/native*.test.ts); here it is the contract as seen from outside.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { after, before, test } from 'node:test';
import { pathToFileURL } from 'node:url';
import { startBackend } from '../../scripts/backend.mjs';
import { upstream } from '../../scripts/upstream.mjs';

let backend, phone;
const call = async (method, url, { token = phone?.deviceToken, body } = {}) => {
  const res = await fetch(`${backend.url}${url}`, {
    method, redirect: 'manual', headers: { ...(token ? { authorization: `Bearer ${token}` } : {}), ...(body ? { 'content-type': 'application/json' } : {}) },
    body: body && JSON.stringify(body),
  });
  const text = await res.text();
  return { status: res.status, body: text.startsWith('{') || text.startsWith('[') ? JSON.parse(text) : text };
};
const pair = async () => {
  const code = new URL(await backend.controls['/pair']()).hash.slice('#pair='.length);
  return { code, answer: await call('POST', '/v1/native/pair', { token: null, body: { code, deviceName: 'Test iPhone' } }) };
};
const today = () => new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Chicago' }).format(new Date());
const event = (kind, more = {}) => ({ id: randomUUID(), kind, capturedAt: new Date().toISOString(), date: today(), ...more });
const send = async (...events) => (await call('POST', '/v1/native/events', { body: { events, snapshotDate: today() } })).body;

before(async () => {
  backend = await startBackend(8850);
  phone = (await pair()).answer.body;
});
after(() => backend?.stop());

test('both sides test "what is left" with the same examples', () => {
  const ours = readFileSync(new URL('../../Core/Tests/BodyCoreTests/Fixtures/glance.json', import.meta.url), 'utf8');
  const files = execFileSync('git', ['ls-files', '*glance.json'], { cwd: upstream, encoding: 'utf8' }).trim().split('\n');
  assert.deepEqual(JSON.parse(readFileSync(path.join(upstream, files[0]), 'utf8')), JSON.parse(ours));
});

test('a pairing code works once and gives two different tokens', async () => {
  const { code, answer } = await pair();
  assert.equal(answer.status, 200);
  assert.match(answer.body.deviceToken, /^btd_/);
  assert.match(answer.body.uiToken, /^btu_/);
  assert.equal((await call('POST', '/v1/native/pair', { token: null, body: { code, deviceName: 'Another' } })).status, 401);
});

test('each token opens only its own door', async () => {
  const at = async (token, url, method = 'GET', body) => (await call(method, url, { token, body })).status;
  assert.equal(await at(phone.uiToken, '/v1/native/api/log?date=' + today()), 200);
  assert.equal(await at(phone.uiToken, '/v1/native/api/goals', 'PUT', {}), 403);
  assert.equal(await at(phone.uiToken, '/v1/native/api/native/pairings', 'POST', {}), 403);
  assert.equal(await at(phone.uiToken, '/v1/native/snapshot'), 401);
  assert.equal(await at(phone.deviceToken, '/v1/native/api/log?date=' + today()), 401);
  assert.equal(await at(phone.deviceToken, '/api/log?date=' + today()), 401);
  assert.equal(await at(null, '/v1/native/snapshot'), 401);
  assert.equal(await at(null, '/v1/native/health/pending'), 401);
});

test('a log sent again after a lost answer counts once, and undo takes it back', async () => {
  const { body: snapshot } = await call('GET', `/v1/native/snapshot?date=${today()}`);
  const eaten = (s) => s.days.find((d) => d.date === today()).eaten.kcal;
  const food = snapshot.usuals.foods[0];
  const e = event('food.log', { foodId: food.id, grams: food.grams });
  const one = await send(e);
  assert.equal(one.results[0].status, 'applied');
  assert.ok(Math.abs(eaten(one.snapshot) - eaten(snapshot) - food.kcal) < 1);
  const two = await send(e);
  assert.equal(two.results[0].duplicate, true);
  assert.equal(eaten(two.snapshot), eaten(one.snapshot));
  const undone = await send(event('undo', { eventId: e.id }));
  assert.equal(eaten(undone.snapshot), eaten(snapshot));
  assert.ok(undone.snapshot.cursor > one.snapshot.cursor);
});

test('an outage loses nothing and doubles nothing', async () => {
  const e = event('weight.manual', { weightLb: 170.2, measuredAt: new Date().toISOString(), source: 'phone' });
  await backend.controls['/down']();
  await assert.rejects(send(e));
  await backend.controls['/up']();
  await send(e);
  await send(e);
  const all = await backend.controls['/weights']();
  assert.equal(all.filter((w) => Math.abs(w.weightLb - 170.2) < 0.05).length, 1);
});

test('someone else on the scale is held, and today stays as it was', async () => {
  const reading = (grams, minutes) => event('scale.reading', { weightGrams: grams, measuredAt: new Date(Date.now() - minutes * 60_000).toISOString() });
  const before = (await backend.controls['/weights']()).length;
  const { results, snapshot } = await send(reading(68_000, 30));
  assert.ok(results[0].quarantineId);
  assert.equal(snapshot.quarantine.count, 1);
  assert.equal((await backend.controls['/weights']()).length, before);
  const { body: held } = await call('GET', '/v1/native/quarantine');
  assert.equal(held.items.length, 1);
  const cleared = await send(event('quarantine.discard', { readingId: held.items[0].id }));
  assert.equal(cleared.snapshot.quarantine.count, 0);
});

test('Health writing stays off until accepted, and never contains body fat', async () => {
  assert.equal((await call('GET', '/v1/native/health/pending')).body.enabled, false);
  assert.equal((await call('PUT', '/v1/native/settings', { body: { healthWrites: true, acceptedState: 'none_found' } })).status, 409, 'Not the state on the server');
  await call('PUT', '/v1/native/health/writer', { body: { state: 'none_found', writers: [] } });
  assert.equal((await call('PUT', '/v1/native/settings', { body: { healthWrites: true, acceptedState: 'none_found' } })).body.writesOn, true);
  const { body: queue } = await call('GET', '/v1/native/health/pending');
  assert.ok(queue.ops.length > 0);
  assert.doesNotMatch(JSON.stringify(queue), /fatPct|bodyFat|impedance|lean|bmi/i);
});

test('existing-backend fallback mode (/v1/tools/*) logs, reads, deletes, views goals, and logs weight without native endpoints', async () => {
  const apiToken = 'meadow-harbor-quartz';
  await backend.web('POST', '/tokens', { name: 'iPhone Fallback Test', secret: apiToken });

  const tool = async (name, body = {}, token = apiToken) => call('POST', `/v1/tools/${name}`, { token, body });

  const slotsRes = await tool('list_meal_slots');
  assert.equal(slotsRes.status, 200);
  assert.equal(slotsRes.body.isError, false);
  assert.match(slotsRes.body.text, /id [0-9a-f-]{36}/i);

  const goalsRes = await tool('get_goals', { date: today() });
  assert.equal(goalsRes.status, 200);
  assert.equal(goalsRes.body.isError, false);
  assert.match(goalsRes.body.text, /Calories/i);
  assert.match(goalsRes.body.text, /Protein/i);

  const searchRes = await tool('search_foods', { query: 'Test banana' });
  assert.equal(searchRes.status, 200);
  assert.equal(searchRes.body.isError, false);
  const foodIdMatch = searchRes.body.text.match(/Test banana[^\n]*— id ([0-9a-f-]{36})/i);
  assert.ok(foodIdMatch, `Expected Test banana id in search output: ${searchRes.body.text}`);
  const bananaId = foodIdMatch[1];

  const dayBefore = await tool('get_day', { date: today() });
  assert.equal(dayBefore.status, 200);
  assert.equal(dayBefore.body.isError, false);
  assert.doesNotMatch(dayBefore.body.text, /Test banana/);

  // Idempotent log_meal with a slot UUID (e.g. Dinner): sending the same idempotencyKey twice creates only 1 entry.
  const dinnerIdMatch = slotsRes.body.text.match(/Dinner[^\n]*— id ([0-9a-f-]{36})/i);
  assert.ok(dinnerIdMatch, `Expected Dinner slot UUID in list_meal_slots output: ${slotsRes.body.text}`);
  const dinnerSlotId = dinnerIdMatch[1].toLowerCase();
  const idemKey = randomUUID();
  const mealLog1 = await tool('log_meal', {
    meal: dinnerSlotId,
    date: today(),
    status: 'planned',
    idempotencyKey: idemKey,
    items: [{ foodId: bananaId, grams: 120 }],
  });
  assert.equal(mealLog1.status, 200);
  assert.equal(mealLog1.body.isError, false);
  const mealLog2 = await tool('log_meal', {
    meal: dinnerSlotId,
    date: today(),
    status: 'planned',
    idempotencyKey: idemKey,
    items: [{ foodId: bananaId, grams: 120 }],
  });
  assert.equal(mealLog2.status, 200);
  assert.equal(mealLog2.body.isError, false);

  const dayAfterLog = await tool('get_day', { date: today() });
  assert.equal(dayAfterLog.status, 200);
  assert.equal(dayAfterLog.body.isError, false);
  const bananaMatches = [...dayAfterLog.body.text.matchAll(/Test banana[^\n]*\[id ([0-9a-f-]{36})\]/gi)];
  assert.equal(bananaMatches.length, 1, `Expected exactly 1 Test banana entry after idempotent retry: ${dayAfterLog.body.text}`);
  const entryId = bananaMatches[0][1];

  // Confirm planned entry via move_entry
  const confirmRes = await tool('move_entry', { entryId, status: 'eaten' });
  assert.equal(confirmRes.status, 200);
  assert.equal(confirmRes.body.isError, false);

  const deleteRes = await tool('delete_entry', { entryId });
  assert.equal(deleteRes.status, 200);
  assert.equal(deleteRes.body.isError, false);

  const dayAfterDelete = await tool('get_day', { date: today() });
  assert.equal(dayAfterDelete.status, 200);
  assert.equal(dayAfterDelete.body.isError, false);
  assert.doesNotMatch(dayAfterDelete.body.text, /Test banana/);

  const weightRes = await tool('log_weight', { weightLb: 169.8, date: today() });
  assert.equal(weightRes.status, 200);
  assert.equal(weightRes.body.isError, false);
  assert.match(weightRes.body.text, /169\.8 lb/);
  const trendRes = await tool('get_weight_trend', { days: 14 });
  assert.equal(trendRes.status, 200);
  assert.match(trendRes.body.text, /169\.8 lb/);

  const exportRes = await call('GET', `/v1/health/export?date=${today()}`, { token: apiToken });
  assert.equal(exportRes.status, 200);
  assert.ok(Array.isArray(exportRes.body.days));
});

test('existing-backend fallback mode rejects invalid API token with 401', async () => {
  const badDay = await call('POST', '/v1/tools/get_day', { token: 'invalid-token-phrase-000', body: { date: today() } });
  assert.equal(badDay.status, 401);
  const badLog = await call('POST', '/v1/tools/log_food', { token: 'invalid-token-phrase-000', body: { foodId: randomUUID(), grams: 100, meal: 'breakfast' } });
  assert.equal(badLog.status, 401);
});

const docker = (() => { try { execFileSync('docker', ['version'], { stdio: 'ignore', timeout: 10_000 }); return process.platform === 'linux'; } catch { return false; } })();
test('backup, rollback and restore', { skip: docker ? false : 'needs Docker on Linux (runs in CI)' }, async () => {
  const url = new URL(backend.database);
  const pg = (tool, args, options) => execFileSync('docker', ['run', '--rm', '-i', '--network', 'host', 'postgres:17', tool, '-h', '127.0.0.1', '-p', url.port, '-U', 'test', ...args], { maxBuffer: 1 << 28, ...options });
  const postgres = (await import(pathToFileURL(createRequire(path.join(upstream, 'apps/api/package.json')).resolve('postgres')).href)).default;
  const contents = async (database) => {
    const sql = postgres(Object.assign(new URL(url), { pathname: `/${database}` }).href, { max: 1, onnotice: () => {} });
    const tables = (await sql`select schemaname || '.' || quote_ident(tablename) as name from pg_tables where schemaname not in ('pg_catalog', 'information_schema') order by 1`).map((t) => t.name);
    const result = {};
    for (const name of tables) result[name] = (await sql.unsafe(`select count(*)::int as n, md5(coalesce(string_agg(t::text, '|' order by t::text), '')) as sum from ${name} t`))[0];
    await sql.end();
    return result;
  };
  const original = await contents('body');
  const dump = path.join(tmpdir(), `body-${process.pid}.dump`);
  writeFileSync(dump, pg('pg_dump', ['-Fc', 'body']));

  const { rollbackNative } = await backend.from('apps/api/src/db/rollback.ts');
  assert.equal(await rollbackNative(backend.database), 'rolled back');
  const rolled = await contents('body');
  assert.ok(Object.keys(rolled).length < Object.keys(original).length);
  assert.ok(!Object.keys(rolled).some((t) => /native|healthkit|quarantine/.test(t)), Object.keys(rolled).join());
  for (const table of ['public.weights', 'public.foods', 'public.log_entries']) assert.equal(rolled[table]?.n, original[table]?.n, table);

  pg('createdb', ['restored']);
  pg('pg_restore', ['-d', 'restored', '--exit-on-error'], { input: readFileSync(dump) });
  assert.deepEqual(await contents('restored'), original);
});
