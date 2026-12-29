// Builds build/public, the web files inside the iPhone app: calorie_tracker's web app at the pinned commit, plus
// web/bridge.js, minus its service worker (the files are already on the phone, and an old copy must not win).
import { execFileSync } from 'node:child_process';
import { cpSync, existsSync, mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
import { commit, ensureUpstream } from './upstream.mjs';

const root = path.resolve(import.meta.dirname, '..');

export function nativeIndex(html) {
  html = html.replace(/\s*<link rel="manifest"[^>]*>/, '').replace(/\s*<script id="vite-plugin-pwa[^>]*><\/script>/, '');
  if (/registerSW|serviceWorker/.test(html)) throw Error('index.html still registers a service worker');
  const first = html.search(/<script /);
  if (first < 0 || !html.includes('<div id="root">')) throw Error('Not the index.html this was written for');
  return `${html.slice(0, first)}<script src="/bridge.js"></script>\n    ${html.slice(first)}`;
}

export function build() {
  const upstream = ensureUpstream();
  const web = path.join(upstream, 'apps/web');
  const vite = path.dirname(createRequire(path.join(web, 'package.json')).resolve('vite/package.json'));
  execFileSync(process.execPath, [path.join(vite, 'bin/vite.js'), 'build', '--logLevel', 'warn'], {
    cwd: web, stdio: 'inherit', env: { ...process.env, SOURCE_COMMIT: commit },
  });
  const out = path.join(root, 'build/public');
  rmSync(out, { recursive: true, force: true });
  mkdirSync(out, { recursive: true });
  cpSync(path.join(web, 'dist'), out, { recursive: true });
  for (const file of readdirSync(out)) if (/^(sw|registerSW|workbox-.*)\.js$|\.webmanifest$/.test(file)) rmSync(path.join(out, file));
  cpSync(path.join(root, 'web/bridge.js'), path.join(out, 'bridge.js'));
  const index = path.join(out, 'index.html');
  writeFileSync(index, nativeIndex(readFileSync(index, 'utf8')));
  writeFileSync(path.join(out, 'version.txt'), `${commit}\n`);
  writeFileSync(
    path.join(root, 'build/capacitor.config.json'),
    `${JSON.stringify({
      appId: 'com.nickweseman.bodytracker', appName: 'Body Tracker', webDir: 'public', backgroundColor: '#0f131a',
      loggingBehavior: 'none', packageClassList: [], ios: { contentInset: 'never' },
    }, null, 2)}\n`,
  );
  if (!existsSync(path.join(out, 'assets'))) throw Error('The web build is empty');
  return out;
}

if (process.argv[1] === import.meta.filename) console.log('Built', build());
