// A throwaway PostgreSQL 17 for tests, from npm, on Windows, Linux or macOS. Nothing is installed.
import { execFileSync, spawn, spawnSync } from 'node:child_process';
import { existsSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import net from 'node:net';
import { tmpdir } from 'node:os';
import path from 'node:path';

const packages = {
  'win32-x64': 'windows-x64', 'linux-x64': 'linux-x64', 'darwin-arm64': 'darwin-arm64',
};

export async function startPostgres(port) {
  const name = packages[`${process.platform}-${process.arch}`];
  if (!name) throw new Error(`No embedded PostgreSQL for ${process.platform} ${process.arch}`);
  const native = path.join(path.dirname(createRequire(import.meta.url).resolve(`@embedded-postgres/${name}`)), '../native');
  // npm may be set not to run install scripts; without its links the libraries are not found.
  const linked = path.join(native, '.linked');
  if (process.platform !== 'win32' && !existsSync(linked)) {
    execFileSync(process.execPath, ['scripts/hydrate-symlinks.js'], { cwd: path.join(native, '..'), stdio: 'ignore' });
    writeFileSync(linked, '');
  }
  const bin = (tool) => path.join(native, 'bin', process.platform === 'win32' ? `${tool}.exe` : tool);
  const data = mkdtempSync(path.join(tmpdir(), 'bt-pg-'));
  const env = { ...process.env, LC_ALL: 'C', LC_MESSAGES: 'C', DYLD_LIBRARY_PATH: path.join(native, 'lib'), LD_LIBRARY_PATH: path.join(native, 'lib') };
  execFileSync(bin('initdb'), ['-D', data, '-U', 'test', '-A', 'trust', '-E', 'UTF8', '--no-sync', '--no-locale'], { env, stdio: 'ignore' });
  const server = spawn(
    bin('postgres'),
    ['-D', data, '-p', String(port), '-c', 'listen_addresses=127.0.0.1', '-c', 'fsync=off', '-c', 'unix_socket_directories='],
    { env, stdio: 'ignore' },
  );
  let exited = false;
  // Never outlive this process, also when it crashes.
  process.on('exit', () => {
    if (exited) return;
    if (process.platform === 'win32') spawnSync('taskkill', ['/F', '/T', '/PID', String(server.pid)], { stdio: 'ignore' });
    else server.kill('SIGINT');
  });
  server.on('exit', () => { exited = true; });
  for (let i = 0; ; i++) {
    if (exited || i > 100) throw new Error('PostgreSQL did not start');
    const open = await new Promise((resolve) => {
      const s = net.connect(port, '127.0.0.1').on('connect', () => { s.destroy(); resolve(true); }).on('error', () => resolve(false));
    });
    if (open) break;
    await new Promise((r) => setTimeout(r, 200));
  }
  return {
    url: (database) => `postgres://test@127.0.0.1:${port}/${database}`,
    async stop() {
      if (!exited) {
        const done = new Promise((r) => server.on('exit', r));
        server.kill('SIGINT');
        await done;
      }
      rmSync(data, { recursive: true, force: true, maxRetries: 5 });
    },
  };
}
