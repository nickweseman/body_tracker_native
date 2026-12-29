// macOS only. Makes the IPAs from one archive, so all of them hold the same code under the same bundle ID:
//   BodyTracker.ipa             phone and Watch
//   BodyTracker-phone-only.ipa  no Watch app, for tools that cannot sign one or skip renewing it
//   BodyTracker-ask.ipa         phone and Watch, pairing the scales through iOS's AccessorySetupKit
//   BodyTracker-unsigned.ipa    like the first, without the placeholder signature
// The others carry a placeholder ("ad hoc") signature, whose only use is to show a signing tool which permissions
// the app wants. The tool replaces it.
import { execFileSync } from 'node:child_process';
import { cpSync, existsSync, mkdirSync, rmSync } from 'node:fs';
import path from 'node:path';

const root = path.resolve(import.meta.dirname, '..');
const app = path.join(root, 'build/BodyTracker.xcarchive/Products/Applications/BodyTracker.app');
const sh = (command, ...args) => execFileSync(command, args, { stdio: ['ignore', 'inherit', 'inherit'], timeout: 120_000 });
const group = 'ios/Widgets/Widgets.entitlements';
// Inside out: a signature covers what is inside the bundle.
const bundles = [
  ['Watch/BodyTrackerWatch.app/PlugIns/BodyTrackerWatchWidgets.appex', group], ['Watch/BodyTrackerWatch.app', group],
  ['PlugIns/BodyTrackerWidgets.appex', group], ['PlugIns/BodyTrackerShare.appex', group], ['', 'ios/App/App.entitlements'],
];
const plist = (bundle, ...command) => sh('plutil', ...command, path.join(bundle, 'Info.plist'));

// Watch extensions and phone extensions both declare how the system starts them.
const variants = {
  'BodyTracker-unsigned': null,
  BodyTracker: () => {},
  'BodyTracker-phone-only': (bundle) => rmSync(path.join(bundle, 'Watch'), { recursive: true }),
  'BodyTracker-ask': (bundle) => {
    plist(bundle, '-replace', 'BTAccessorySetupEnabled', '-bool', 'YES');
    plist(bundle, '-insert', 'NSAccessorySetupKitSupports', '-json', '["Bluetooth"]');
    plist(bundle, '-insert', 'NSAccessorySetupBluetoothCompanyIdentifiers', '-json', '["06D0"]');
    plist(bundle, '-insert', 'NSAccessorySetupBluetoothNames', '-json', '["Fitness Scale", "Nutrition Scale"]');
  },
};
for (const [name, change] of Object.entries(variants)) {
  const dir = path.join(root, 'build/ipa', name);
  rmSync(dir, { recursive: true, force: true });
  mkdirSync(path.join(dir, 'Payload'), { recursive: true });
  const bundle = path.join(dir, 'Payload/BodyTracker.app');
  cpSync(app, bundle, { recursive: true, verbatimSymlinks: true });
  if (change) {
    change(bundle);
    for (const [inner, entitlements] of bundles) {
      const target = path.join(bundle, inner);
      if (!existsSync(target)) continue;
      const frameworks = path.join(target, 'Frameworks');
      if (existsSync(frameworks)) sh('bash', '-c', `for f in "${frameworks}"/*; do codesign -f -s - "$f"; done`);
      sh('codesign', '-f', '-s', '-', '--entitlements', path.join(root, entitlements), '--generate-entitlement-der', target);
    }
  }
  execFileSync('zip', ['-qry', path.join(root, 'build', `${name}.ipa`), 'Payload'], { cwd: dir, timeout: 120_000 });
  rmSync(dir, { recursive: true });
  console.log(`Made ${name}.ipa`);
}
