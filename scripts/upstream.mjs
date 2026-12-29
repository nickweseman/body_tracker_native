// Gets calorie_tracker (the server and web app) at the commit in web/UPSTREAM_COMMIT, into build/.
// CALORIE_TRACKER_DIR uses an existing checkout instead.
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync } from 'node:fs';
import path from 'node:path';

const root = path.resolve(import.meta.dirname, '..');
export const commit = readFileSync(path.join(root, 'web/UPSTREAM_COMMIT'), 'utf8').trim();
export const upstream = process.env.CALORIE_TRACKER_DIR
  ? path.resolve(process.env.CALORIE_TRACKER_DIR)
  : path.join(root, 'build/calorie_tracker');

const run = (command, args, cwd) =>
  execFileSync(command, args, { cwd, stdio: 'inherit', shell: process.platform === 'win32' });

export function ensureUpstream() {
  if (process.env.CALORIE_TRACKER_DIR) return upstream;
  if (!existsSync(path.join(upstream, '.git'))) {
    mkdirSync(upstream, { recursive: true });
    run('git', ['init', '-q'], upstream);
    run('git', ['remote', 'add', 'origin', 'https://github.com/nickweseman/calorie_tracker.git'], upstream);
  }
  const head = () => {
    try {
      return execFileSync('git', ['rev-parse', 'HEAD'], { cwd: upstream, encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim();
    } catch {
      return '';
    }
  };
  if (head() !== commit) {
    run('git', ['fetch', '-q', '--depth', '1', 'origin', commit], upstream);
    run('git', ['checkout', '-q', '--force', commit], upstream);
  }
  if (!existsSync(path.join(upstream, 'node_modules'))) run('npm', ['ci', '--no-audit', '--no-fund'], upstream);
  return upstream;
}

if (process.argv[1] === import.meta.filename) console.log(ensureUpstream());
