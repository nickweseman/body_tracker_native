import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import test from 'node:test';

const root = path.resolve(import.meta.dirname, '..');
const inspector = path.join(root, 'scripts/inspect-ipa-linux.py');
const upstreamCommit = readFileSync(path.join(root, 'web/UPSTREAM_COMMIT'), 'utf8').trim();

function findPython() {
  for (const candidate of process.platform === 'win32' ? ['python', 'python3'] : ['python3', 'python']) {
    const res = spawnSync(candidate, ['--version'], { encoding: 'utf8' });
    if (res.status === 0) return candidate;
  }
  throw new Error('Python 3 is required to run inspect-ipa-linux.py tests');
}

const PYTHON = findPython();

// Helper that invokes Python stdlib to construct a synthetic IPA with real binary plists
// and real Mach-O / Fat Mach-O headers + LC_CODE_SIGNATURE embedded XML entitlements.
const BUILD_FIXTURE_PY = `
import json, plistlib, struct, sys, zipfile
from pathlib import Path

cfg = json.loads(sys.stdin.read())
out_path = Path(cfg["out"])

def make_macho_slice(cputype, entitlements, payload_bytes=b""):
    header_size = 32
    load_cmds = b""
    sig_blob = b""
    ncmds = 0
    if entitlements is not None:
        xml = plistlib.dumps(entitlements, fmt=plistlib.FMT_XML)
        ent_blob = struct.pack(">II", 0xFADE7171, 8 + len(xml)) + xml
        superblob_header = struct.pack(">III", 0xFADE0CC0, 12 + 8 + len(ent_blob), 1)
        index_entry = struct.pack(">II", 5, 12 + 8)
        sig_blob = superblob_header + index_entry + ent_blob
        # Place code signature after header + 16-byte LC_CODE_SIGNATURE + payload
        dataoff = header_size + 16 + len(payload_bytes)
        load_cmds = struct.pack("<IIII", 0x1D, 16, dataoff, len(sig_blob))
        ncmds = 1
    header = struct.pack("<IIIIIIII", 0xFEEDFACF, cputype, 0, 2, ncmds, len(load_cmds), 0, 0)
    return header + load_cmds + payload_bytes + sig_blob

def make_macho(archs, entitlements, payload_bytes=b""):
    cputypes = {"arm64": 0x0100000C, "arm64_32": 0x0200000C, "x86_64": 0x01000007}
    if len(archs) == 1:
        return make_macho_slice(cputypes[archs[0]], entitlements, payload_bytes)
    slices = [(cputypes[a], make_macho_slice(cputypes[a], entitlements, payload_bytes)) for a in archs]
    header_len = 8 + 20 * len(slices)
    fat_header = struct.pack(">II", 0xCAFEBABE, len(slices))
    arch_entries = b""
    body = b""
    offset = header_len
    for ct, sl in slices:
        arch_entries += struct.pack(">IIIII", ct, 0, offset, len(sl), 0)
        body += sl
        offset += len(sl)
    return fat_header + arch_entries + body

sha = cfg.get("sha", "85f2dfc")
upstream = cfg["upstream"]
phone_only = cfg.get("phone_only", False)
ask = cfg.get("ask", False)
unsigned = cfg.get("unsigned", False)
overrides = cfg.get("overrides", {})

phone_ents = None if unsigned else overrides.get("phone_ents", {
    "com.apple.developer.healthkit": True,
    "com.apple.developer.healthkit.background-delivery": True,
    "com.apple.security.application-groups": ["group.com.nickweseman.bodytracker"],
})
group_ents = None if unsigned else overrides.get("group_ents", {
    "com.apple.security.application-groups": ["group.com.nickweseman.bodytracker"],
})

phone_info = {
    "CFBundleIdentifier": "com.nickweseman.bodytracker",
    "CFBundleExecutable": "BodyTracker",
    "MinimumOSVersion": "26.0",
    "BTBuild": sha,
    "UIBackgroundModes": ["bluetooth-central", "fetch"],
    "BGTaskSchedulerPermittedIdentifiers": ["com.nickweseman.bodytracker.refresh"],
    "CFBundleURLTypes": [{"CFBundleURLName": "com.nickweseman.bodytracker", "CFBundleURLSchemes": ["bodytracker"]}],
    "NSAppTransportSecurity": {"NSAllowsLocalNetworking": True},
    "BTAccessorySetupEnabled": ask,
    "NSBluetoothAlwaysUsageDescription": "Reads your weight from the body scale, also with the app closed.",
    "NSCameraUsageDescription": "Scans barcodes, nutrition labels and meals.",
    "NSMicrophoneUsageDescription": "Records what you say you ate for logging.",
    "NSPhotoLibraryUsageDescription": "Lets you pick photos of labels and meals.",
    "NSHealthUpdateUsageDescription": "Saves the food you ate and your weigh-ins from now on.",
    "NSHealthShareUsageDescription": "Reads weigh-ins, steps, energy, sleep, resting heart rate and workouts.",
}
if ask:
    phone_info["NSAccessorySetupKitSupports"] = ["Bluetooth"]
    phone_info["NSAccessorySetupBluetoothCompanyIdentifiers"] = ["06D0"]
    phone_info["NSAccessorySetupBluetoothNames"] = ["Fitness Scale", "Nutrition Scale"]
phone_info.update(overrides.get("phone_info", {}))
for k in overrides.get("delete_phone_info_keys", []):
    phone_info.pop(k, None)

widgets_info = {
    "CFBundleIdentifier": "com.nickweseman.bodytracker.widgets",
    "CFBundleExecutable": "BodyTrackerWidgets",
    "MinimumOSVersion": "26.0",
    "BTBuild": sha,
    "NSExtension": {"NSExtensionPointIdentifier": "com.apple.widgetkit-extension"},
}
widgets_info.update(overrides.get("widgets_info", {}))

share_info = {
    "CFBundleIdentifier": "com.nickweseman.bodytracker.share",
    "CFBundleExecutable": "BodyTrackerShare",
    "MinimumOSVersion": "26.0",
    "BTBuild": sha,
    "NSExtension": {"NSExtensionPointIdentifier": "com.apple.share-services"},
}
share_info.update(overrides.get("share_info", {}))

watch_info = {
    "CFBundleIdentifier": "com.nickweseman.bodytracker.watchkitapp",
    "CFBundleExecutable": "BodyTrackerWatch",
    "MinimumOSVersion": "26.0",
    "BTBuild": sha,
    "WKApplication": True,
    "WKCompanionAppBundleIdentifier": "com.nickweseman.bodytracker",
}
watch_info.update(overrides.get("watch_info", {}))

watch_widgets_info = {
    "CFBundleIdentifier": "com.nickweseman.bodytracker.watchkitapp.widgets",
    "CFBundleExecutable": "BodyTrackerWatchWidgets",
    "MinimumOSVersion": "26.0",
    "BTBuild": sha,
    "NSExtension": {"NSExtensionPointIdentifier": "com.apple.widgetkit-extension"},
}
watch_widgets_info.update(overrides.get("watch_widgets_info", {}))

cap_cfg = {
    "appId": "com.nickweseman.bodytracker",
    "appName": "Body Tracker",
    "webDir": "public",
}
cap_cfg.update(overrides.get("capacitor_config", {}))

with zipfile.ZipFile(out_path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
    def add_plist(rel, obj):
        zf.writestr(rel, plistlib.dumps(obj, fmt=plistlib.FMT_BINARY))

    phone_payload = overrides.get("phone_exe_extra", "").encode("utf-8") + b"\\x00localhost\\x00"
    add_plist("Payload/BodyTracker.app/Info.plist", phone_info)
    zf.writestr(
        "Payload/BodyTracker.app/BodyTracker",
        make_macho(overrides.get("phone_archs", ["arm64"]), phone_ents, phone_payload),
    )

    add_plist("Payload/BodyTracker.app/PlugIns/BodyTrackerWidgets.appex/Info.plist", widgets_info)
    zf.writestr(
        "Payload/BodyTracker.app/PlugIns/BodyTrackerWidgets.appex/BodyTrackerWidgets",
        make_macho(["arm64"], group_ents),
    )

    add_plist("Payload/BodyTracker.app/PlugIns/BodyTrackerShare.appex/Info.plist", share_info)
    zf.writestr(
        "Payload/BodyTracker.app/PlugIns/BodyTrackerShare.appex/BodyTrackerShare",
        make_macho(["arm64"], group_ents),
    )

    if not phone_only and not overrides.get("omit_watch", False):
        add_plist("Payload/BodyTracker.app/Watch/BodyTrackerWatch.app/Info.plist", watch_info)
        zf.writestr(
            "Payload/BodyTracker.app/Watch/BodyTrackerWatch.app/BodyTrackerWatch",
            make_macho(["arm64_32", "arm64"], group_ents),
        )
        add_plist(
            "Payload/BodyTracker.app/Watch/BodyTrackerWatch.app/PlugIns/BodyTrackerWatchWidgets.appex/Info.plist",
            watch_widgets_info,
        )
        zf.writestr(
            "Payload/BodyTracker.app/Watch/BodyTrackerWatch.app/PlugIns/BodyTrackerWatchWidgets.appex/BodyTrackerWatchWidgets",
            make_macho(["arm64_32", "arm64"], group_ents),
        )

    zf.writestr("Payload/BodyTracker.app/capacitor.config.json", json.dumps(cap_cfg))
    zf.writestr("Payload/BodyTracker.app/Metadata.appintents/version.json", "{}")
    zf.writestr("Payload/BodyTracker.app/public/index.html", overrides.get("index_html", "<html><body><div id='root'></div></body></html>"))
    zf.writestr("Payload/BodyTracker.app/public/bridge.js", overrides.get("bridge_js", "console.log('bridge');"))
    zf.writestr("Payload/BodyTracker.app/public/version.txt", upstream + "\\n")
    # Include React Router's portless http://localhost SSR fallback to prove no false positive
    zf.writestr(
        "Payload/BodyTracker.app/public/assets/index-test.js",
        overrides.get("asset_js", "const origin = typeof window === 'undefined' ? 'http://localhost' : window.location.origin;"),
    )
    for rel, content in overrides.get("extra_files", {}).items():
        zf.writestr(rel, content)
`;

function buildIpa(dir, name, options = {}) {
  const out = path.join(dir, name);
  execFileSync(PYTHON, ['-c', BUILD_FIXTURE_PY], {
    input: JSON.stringify({ out, upstream: upstreamCommit, ...options }),
    encoding: 'utf8',
  });
  return out;
}

function runInspector(ipaPath, extraArgs = []) {
  const res = spawnSync(
    PYTHON,
    [inspector, ipaPath, '--expected-sha', '85f2dfc', '--upstream-commit', upstreamCommit, ...extraArgs],
    { encoding: 'utf8' },
  );
  return { status: res.status, stdout: res.stdout, stderr: res.stderr };
}

test('valid full, phone-only, ask, and unsigned synthetic IPAs all pass', () => {
  const dir = mkdtempSync(path.join(tmpdir(), 'bt-ipa-test-'));
  try {
    for (const [name, opts, flags] of [
      ['BodyTracker.ipa', {}, []],
      ['BodyTracker-phone-only.ipa', { phone_only: true }, ['--phone-only']],
      ['BodyTracker-ask.ipa', { ask: true }, ['--ask']],
      ['BodyTracker-unsigned.ipa', { unsigned: true }, ['--unsigned']],
    ]) {
      const ipa = buildIpa(dir, name, opts);
      const res = runInspector(ipa, flags);
      assert.equal(res.status, 0, `${name} should pass:\n${res.stdout}\n${res.stderr}`);
      assert.match(res.stdout, /SUMMARY: PASS/);
    }
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('fails with named assertion on wrong bundle IDs (phone, widgets, watch)', () => {
  const dir = mkdtempSync(path.join(tmpdir(), 'bt-ipa-test-'));
  try {
    const ipa = buildIpa(dir, 'bad-ids.ipa', {
      overrides: {
        phone_info: { CFBundleIdentifier: 'com.example.wrong' },
        widgets_info: { CFBundleIdentifier: 'com.example.wrong.widgets' },
        watch_info: { CFBundleIdentifier: 'com.example.wrong.watch' },
      },
    });
    const res = runInspector(ipa);
    assert.equal(res.status, 1);
    assert.match(res.stdout, /FAIL  phone bundle ID:/);
    assert.match(res.stdout, /FAIL  widgets bundle ID:/);
    assert.match(res.stdout, /FAIL  watch bundle ID:/);
    assert.match(res.stdout, /FAILED ASSERTIONS/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('fails with named assertion when embedded Watch app is missing', () => {
  const dir = mkdtempSync(path.join(tmpdir(), 'bt-ipa-test-'));
  try {
    const ipa = buildIpa(dir, 'no-watch.ipa', { overrides: { omit_watch: true } });
    const res = runInspector(ipa);
    assert.equal(res.status, 1);
    assert.match(res.stdout, /FAIL  embedded watch app present:/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('fails with named assertions on missing HealthKit, App Group, or bluetooth-central mode', () => {
  const dir = mkdtempSync(path.join(tmpdir(), 'bt-ipa-test-'));
  try {
    const ipa = buildIpa(dir, 'bad-ents.ipa', {
      overrides: {
        phone_ents: { 'com.apple.security.application-groups': ['group.wrong'] },
        phone_info: { UIBackgroundModes: ['fetch'], MinimumOSVersion: '17.0' },
        delete_phone_info_keys: ['NSHealthUpdateUsageDescription'],
      },
    });
    const res = runInspector(ipa);
    assert.equal(res.status, 1);
    assert.match(res.stdout, /FAIL  phone App Group entitlement:/);
    assert.match(res.stdout, /FAIL  phone HealthKit entitlement:/);
    assert.match(res.stdout, /FAIL  phone HealthKit background-delivery entitlement:/);
    assert.match(res.stdout, /FAIL  phone UIBackgroundModes:/);
    assert.match(res.stdout, /FAIL  phone minimum OS:/);
    assert.match(res.stdout, /FAIL  phone NSHealthUpdateUsageDescription present/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('fails with named assertions on dev endpoints in capacitor config, Info.plist, executable, and JS assets', () => {
  const dir = mkdtempSync(path.join(tmpdir(), 'bt-ipa-test-'));
  try {
    const ipa = buildIpa(dir, 'dev-endpoints.ipa', {
      overrides: {
        capacitor_config: { server: { url: 'http://192.168.1.50:5173' } },
        phone_info: {
          NSAppTransportSecurity: { NSAllowsArbitraryLoads: true },
          BTDebugServer: 'http://localhost:8790',
        },
        phone_exe_extra: 'http://127.0.0.1:8791/v1/native/snapshot',
        asset_js: 'const api = "http://localhost:5173/api";',
        bridge_js: 'const dev = "https://abc.trycloudflare.com";',
      },
    });
    const res = runInspector(ipa);
    assert.equal(res.status, 1);
    assert.match(res.stdout, /FAIL  capacitor\.config\.json has dev server\.url:/);
    assert.match(res.stdout, /FAIL  phone no dev endpoints in Info\.plist:/);
    assert.match(res.stdout, /FAIL  phone ATS allows arbitrary loads:/);
    assert.match(res.stdout, /FAIL  phone no dev endpoints in executable:/);
    assert.match(res.stdout, /FAIL  public\/bridge\.js has no dev endpoints:/);
    assert.match(res.stdout, /FAIL  public\/assets JS bundles have no dev endpoints:/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('fails with named assertions on BIA identifier, test hook, simulator arch, or bundled service worker', () => {
  const dir = mkdtempSync(path.join(tmpdir(), 'bt-ipa-test-'));
  try {
    const ipa = buildIpa(dir, 'bad-binary.ipa', {
      overrides: {
        phone_archs: ['x86_64'],
        phone_exe_extra: 'HKQuantityTypeIdentifierBodyFatPercentage BT_PAIR',
        extra_files: { 'Payload/BodyTracker.app/public/sw.js': 'self.addEventListener("fetch", () => {});' },
      },
    });
    const res = runInspector(ipa);
    assert.equal(res.status, 1);
    assert.match(res.stdout, /FAIL  phone device architecture \(arm64, no x86_64\):/);
    assert.match(res.stdout, /FAIL  phone no BIA or HRV identifiers:/);
    assert.match(res.stdout, /FAIL  phone no test hooks:/);
    assert.match(res.stdout, /FAIL  no service worker bundled:/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
