// Runs one command with its own time limit, and says so before it starts: a hang then ends early, with its name,
// instead of using up the whole job. Usage: node scripts/run.mjs <seconds> <command> [args…]
// Exit code 124 means it was stopped here, which is a hang or a slow machine and never "no Mac was free".
import { spawn } from 'node:child_process';

const [seconds, command, ...args] = process.argv.slice(2);
const stamp = () => new Date().toISOString().slice(11, 19);
console.error(`${stamp()} [${seconds}s] ${command} ${args.map((a) => (/\s/.test(a) ? `'${a}'` : a)).join(' ')}`);
const started = Date.now();
const child = spawn(command, args, { stdio: 'inherit', detached: true });
let late = false;
const limit = setTimeout(() => {
  late = true;
  console.error(`::error::TIMEOUT after ${seconds}s: ${command} ${args.join(' ')}`);
  const signal = (s) => { try { process.kill(-child.pid, s); } catch { /* gone */ } };
  signal('SIGTERM');
  setTimeout(() => signal('SIGKILL'), 5000).unref();
}, Number(seconds) * 1000);
child.on('error', (err) => { console.error(err.message); process.exit(127); });
child.on('exit', (code) => {
  clearTimeout(limit);
  console.error(`${stamp()} ${late ? 'stopped' : `exit ${code}`} after ${Math.round((Date.now() - started) / 1000)}s`);
  process.exit(late ? 124 : code ?? 1);
});
