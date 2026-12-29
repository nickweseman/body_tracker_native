// The environment calorie_tracker's own test suite runs in: the same on every machine. Its tests need a session secret and
// a server that lives in Chicago; a CI machine has no secret and is on UTC. Nothing else is passed on, so a developer's
// real keys never reach the tests.
export function serverTestEnv(databaseUrl, machine = process.env) {
  const env = { TEST_DATABASE_URL: databaseUrl, SESSION_SECRET: 'test-only-session-secret-0123456789', TZ: 'America/Chicago' };
  for (const name of ['PATH', 'HOME', 'SystemRoot', 'TEMP', 'TMP', 'TMPDIR']) if (machine[name] !== undefined) env[name] = machine[name];
  return env;
}
