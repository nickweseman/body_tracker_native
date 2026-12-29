// macOS only. Checks a built IPA without a device and fails if anything is off.
//   node scripts/inspect-ipa.mjs build/BodyTracker.ipa <build sha> [--phone-only] [--ask] [--unsigned]
import { execFileSync } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, readdirSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';

const [ipa, sha] = process.argv.slice(2);
const has = (flag) => process.argv.includes(flag);
const dir = mkdtempSync(path.join(tmpdir(), 'ipa-'));
execFileSync('unzip', ['-q', ipa, '-d', dir]);
const app = path.join(dir, 'Payload/BodyTracker.app');
const read = (command, ...args) => execFileSync(command, args, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'], maxBuffer: 1 << 28 });
const plist = (bundle) => JSON.parse(read('plutil', '-convert', 'json', '-o', '-', path.join(bundle, 'Info.plist')));
let failed = false;
const check = (name, actual, expected) => {
  const ok = JSON.stringify(actual) === JSON.stringify(expected);
  failed ||= !ok;
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}: ${JSON.stringify(actual)}${ok ? '' : ` (expected ${JSON.stringify(expected)})`}`);
};
const note = (text) => console.log(`      ${text}`);

console.log(`# ${path.basename(ipa)}, ${(statSync(ipa).size / 1e6).toFixed(1)} MB`);
const base = 'com.nickweseman.bodytracker', group = ['group.com.nickweseman.bodytracker'];
const watch = path.join(app, 'Watch/BodyTrackerWatch.app');
const bundles = [
  ['phone', app, base], ['widgets', path.join(app, 'PlugIns/BodyTrackerWidgets.appex'), `${base}.widgets`],
  ['share', path.join(app, 'PlugIns/BodyTrackerShare.appex'), `${base}.share`],
  ...(has('--phone-only') ? [] : [
    ['watch', watch, `${base}.watchkitapp`], ['watch widgets', path.join(watch, 'PlugIns/BodyTrackerWatchWidgets.appex'), `${base}.watchkitapp.widgets`],
  ]),
];
check('phone extensions', readdirSync(path.join(app, 'PlugIns')).sort(), ['BodyTrackerShare.appex', 'BodyTrackerWidgets.appex']);
if (has('--phone-only')) check('has a Watch folder', existsSync(path.join(app, 'Watch')), false);
else {
  check('watch apps', readdirSync(path.join(app, 'Watch')), ['BodyTrackerWatch.app']);
  check('watch extensions', readdirSync(path.join(watch, 'PlugIns')), ['BodyTrackerWatchWidgets.appex']);
}

for (const [name, bundle, id] of bundles) {
  const info = plist(bundle);
  check(`${name} bundle ID`, info.CFBundleIdentifier, id);
  check(`${name} minimum OS`, info.MinimumOSVersion, '26.0');
  check(`${name} build`, info.BTBuild, sha);
  const executable = path.join(bundle, info.CFBundleExecutable);
  const archs = read('lipo', '-archs', executable).trim();
  check(`${name} is built for a device`, archs.split(' ').includes('arm64'), true);
  note(`${name}: ${archs}, ${(statSync(executable).size / 1e6).toFixed(1)} MB`);
  // BIA is nowhere: neither the identifiers nor words for them in any executable.
  const text = readFileSync(executable, 'latin1');
  check(`${name} names no body fat, lean mass or BMI type`, /BodyFatPercentage|LeanBodyMass|BodyMassIndex|HeartRateVariability/.test(text), false);
  check(`${name} has no test hooks`, /BT_PAIR|BT_SCRIPT|BT_DEMO/.test(text), false);
  if (!has('--unsigned')) {
    const wanted = JSON.parse(execFileSync('plutil', ['-convert', 'json', '-o', '-', '-'], {
      input: read('codesign', '-d', '--entitlements', '-', '--xml', bundle), encoding: 'utf8',
    }));
    check(`${name} wants its App Group`, wanted['com.apple.security.application-groups'], group);
    if (name === 'phone') {
      check('phone wants Apple Health', wanted['com.apple.developer.healthkit'], true);
      check('phone wants Health in background', wanted['com.apple.developer.healthkit.background-delivery'], true);
    } else check(`${name} wants nothing else`, Object.keys(wanted), ['com.apple.security.application-groups']);
  }
}

const info = plist(app);
check('background modes', info.UIBackgroundModes, ['bluetooth-central', 'fetch']);
check('URL scheme', info.CFBundleURLTypes[0].CFBundleURLSchemes, ['bodytracker']);
for (const key of ['BluetoothAlways', 'Camera', 'Microphone', 'HealthUpdate', 'HealthShare']) check(`says why: ${key}`, info[`NS${key}UsageDescription`]?.length > 20, true);
check('accessory setup switched on', info.BTAccessorySetupEnabled, has('--ask'));
check('accessory setup declared', info.NSAccessorySetupKitSupports ?? null, has('--ask') ? ['Bluetooth'] : null);
if (!has('--phone-only')) check('watch belongs to phone app', plist(watch).WKCompanionAppBundleIdentifier, base);
for (const file of ['public/index.html', 'public/bridge.js', 'public/version.txt', 'capacitor.config.json', 'Metadata.appintents']) check(file, existsSync(path.join(app, file)), true);
check('web screens are the pinned ones', readFileSync(path.join(app, 'public/version.txt'), 'utf8').trim(), readFileSync(path.join(import.meta.dirname, '../web/UPSTREAM_COMMIT'), 'utf8').trim());
check('has a service worker', existsSync(path.join(app, 'public/sw.js')), false);
check('has a provisioning profile', existsSync(path.join(app, 'embedded.mobileprovision')), false);
note(`frameworks: ${existsSync(path.join(app, 'Frameworks')) ? readdirSync(path.join(app, 'Frameworks')) : 'none'}`);
console.log(failed ? 'FAILED' : 'ALL PASS');
process.exit(failed ? 1 : 0);
