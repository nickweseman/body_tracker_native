// calorie_tracker's own test suite at the pinned commit, in parts that share nothing: each part has its own
// migrated database and runs one file at a time. Without the migrations the first setup fails and the file never
// ends, because its connection stays open; hence also the time limits.
// Usage: node scripts/server-tests.mjs [parts]
import { spawn } from 'node:child_process';
import { readdirSync } from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { startPostgres } from './postgres.mjs';
import { serverTestEnv } from './server-env.mjs';
import { ensureUpstream } from './upstream.mjs';

const parts = Number(process.argv[2] ?? 4);
const api = path.join(ensureUpstream(), 'apps/api');
const pg = await startPostgres(8799);
const postgres = (await import(pathToFileURL(createRequire(path.join(api, 'package.json')).resolve('postgres')).href)).default;
const { runMigrations } = await import(pathToFileURL(path.join(api, 'src/db/migrate.ts')).href);
const admin = postgres(pg.url('postgres'), { max: 1, onnotice: () => {} });
const files = readdirSync(path.join(api, 'test'), { recursive: true }).filter((f) => f.endsWith('.test.ts')).sort();

const one = async (i) => {
  const url = pg.url(`part${i}_test`);
  await runMigrations(url);
  const mine = files.filter((_, at) => at % parts === i).map((f) => path.join('test', f));
  const child = spawn(process.execPath, [
    '--test', '--experimental-test-module-mocks', '--test-concurrency=1', '--test-timeout=60000', '--test-force-exit', '--test-reporter=spec', ...mine,
  ], { cwd: api, env: serverTestEnv(url), stdio: ['ignore', 'pipe', 'pipe'] });
  let out = '';
  for (const s of [child.stdout, child.stderr]) s.on('data', (d) => { out += d; });
  const limit = setTimeout(() => { out += `\nTIMEOUT part ${i}\n`; child.kill('SIGKILL'); }, 300_000);
  const code = await new Promise((r) => child.on('close', r));
  clearTimeout(limit);
  const count = (what) => Number(out.match(new RegExp(`^\\S+ ${what} (\\d+)$`, 'm'))?.[1] ?? NaN);
  if (code !== 0) console.log(out);
  return { code, files: mine.length, tests: count('tests'), pass: count('pass'), fail: count('fail'), skipped: count('skipped') };
};

let failed = true;
try {
  for (let i = 0; i < parts; i++) {
    // The port opens a moment before the server takes connections.
    for (let n = 0; ; n++) {
      try { await admin.unsafe(`create database part${i}_test`); break; } catch (err) { if (err.code !== '57P03' || n > 50) throw err; }
      await new Promise((r) => setTimeout(r, 200));
    }
  }
  const results = await Promise.all(Array.from({ length: parts }, (_, i) => one(i)));
  console.table(results);
  const sum = (key) => results.reduce((n, r) => n + r[key], 0);
  console.log(`server suite: ${sum('pass')} of ${sum('tests')} passed, ${sum('fail')} failed, ${sum('skipped')} skipped, ${files.length} files`);
  failed = results.some((r) => r.code !== 0) || !(sum('tests') > 0);
} finally {
  await admin.end();
  await pg.stop();
}
process.exit(failed ? 1 : 0);
