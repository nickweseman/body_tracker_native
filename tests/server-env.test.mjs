// Tests run 52599063252: the server's suite took its environment from the machine, and failed on one without a secret and on UTC.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import test from 'node:test';
import { serverTestEnv } from '../scripts/server-env.mjs';

const url = 'postgres://test@127.0.0.1:1/part0_test';

test('a bare machine on UTC still gives the server tests a secret and Chicago time', () => {
  const env = serverTestEnv(url, { ...process.env, TZ: 'UTC', SESSION_SECRET: undefined });
  assert.equal(env.TEST_DATABASE_URL, url);
  assert.ok(env.SESSION_SECRET.length >= 32, 'the server refuses a shorter secret');
  const noon = execFileSync(process.execPath, ['-p', 'new Date(2026, 0, 5, 12).toISOString()'], { env, encoding: 'utf8' }).trim();
  assert.equal(noon, '2026-01-05T18:00:00.000Z');
});

test('settings and keys of the machine do not reach the server tests', () => {
  const machine = { PATH: '/bin', TZ: 'UTC', SESSION_SECRET: 'from the machine', GEMINI_API_KEY: 'k', DATABASE_URL: 'postgres://real' };
  assert.deepEqual(serverTestEnv(url, machine), { ...serverTestEnv(url, {}), PATH: '/bin' });
});
