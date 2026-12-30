#!/usr/bin/env python3
"""Cross-platform static IPA inspector (Linux / macOS / Windows, stdlib only).

Unzips an IPA and verifies bundle structure, bundle IDs, embedded Watch app,
entitlements (parsed from Mach-O LC_CODE_SIGNATURE), Info.plist keys,
minimum OS, device architectures, BIA/test-hook exclusions, web bundle
integrity, and absence of dev endpoints.

Usage:
  python3 scripts/inspect-ipa-linux.py <path-to.ipa> [--expected-sha <sha>]
      [--upstream-commit <sha>] [--phone-only] [--ask] [--unsigned]
"""

from __future__ import annotations

import argparse
import json
import os
import plistlib
import re
import struct
import sys
import tempfile
import zipfile
from pathlib import Path
from typing import Any

BASE_BUNDLE_ID = "com.nickweseman.bodytracker"
EXPECTED_APP_GROUP = ["group.com.nickweseman.bodytracker"]
EXPECTED_MIN_OS = "26.0"
EXPECTED_BG_MODES = ["bluetooth-central", "fetch"]
EXPECTED_BG_TASKS = ["com.nickweseman.bodytracker.refresh"]
EXPECTED_URL_SCHEMES = ["bodytracker"]
EXPECTED_PHONE_EXTENSIONS = ["BodyTrackerShare.appex", "BodyTrackerWidgets.appex"]
EXPECTED_WATCH_APPS = ["BodyTrackerWatch.app"]
EXPECTED_WATCH_EXTENSIONS = ["BodyTrackerWatchWidgets.appex"]
REQUIRED_USAGE_KEYS = [
    "NSBluetoothAlwaysUsageDescription",
    "NSCameraUsageDescription",
    "NSMicrophoneUsageDescription",
    "NSPhotoLibraryUsageDescription",
    "NSHealthUpdateUsageDescription",
    "NSHealthShareUsageDescription",
]
REQUIRED_WEB_FILES = [
    "public/index.html",
    "public/bridge.js",
    "public/version.txt",
    "capacitor.config.json",
    "Metadata.appintents",
]

BIA_OR_DECLINED_RE = re.compile(
    rb"BodyFatPercentage|LeanBodyMass|BodyMassIndex|HeartRateVariability"
)
TEST_HOOK_RE = re.compile(rb"BT_PAIR|BT_SCRIPT|BT_DEMO")

# Dev-endpoint patterns for executables (matches explicit dev URLs / hosts / test ports;
# does not false-positive on bare "localhost" used by Capacitor's capacitor://localhost).
EXEC_DEV_ENDPOINT_RE = re.compile(
    rb"(?:"
    rb"(?:https?|wss?)://localhost\b"
    rb"|(?:https?|wss?)://127\.0\.0\.1\b"
    rb"|\blocalhost:\d+"
    rb"|\b127\.0\.0\.1(?::\d+)?"
    rb"|\b0\.0\.0\.0:\d+"
    rb"|(?:https?|wss?)://(?:192\.168\.|10\.\d+\.\d+\.\d+|172\.(?:1[6-9]|2\d|3[01])\.)"
    rb"|(?:https?|wss?)://[^\s\"'<>\\)\x00-\x1f]*(?:ngrok|trycloudflare|localtest\.me)"
    rb"|(?:https?|wss?)://[a-zA-Z0-9._-]+\.local(?::\d+)?\b"
    rb"|:879[01]\b"
    rb")",
    re.IGNORECASE,
)

# Dev-endpoint patterns for Info.plist, capacitor.config.json, index.html, bridge.js
STRICT_DEV_ENDPOINT_RE = re.compile(
    r"(?:"
    r"(?:https?|wss?)://localhost\b"
    r"|(?:https?|wss?)://127\.0\.0\.1\b"
    r"|\blocalhost(?::\d+)?"
    r"|\b127\.0\.0\.1(?::\d+)?"
    r"|\b0\.0\.0\.0(?::\d+)?"
    r"|(?:https?|wss?)://(?:192\.168\.|10\.\d+\.\d+\.\d+|172\.(?:1[6-9]|2\d|3[01])\.)"
    r"|ngrok|trycloudflare|localtest\.me"
    r"|(?:https?|wss?)://[a-zA-Z0-9._-]+\.local(?::\d+)?\b"
    r"|:879[01]\b"
    r")",
    re.IGNORECASE,
)

# Dev-endpoint patterns for bundled third-party/Vite JS assets under public/assets/*.js
# (excludes React Router's portless `http://localhost` SSR fallback string while catching
# any dev server port, loopback IP, LAN IP, tunnel, or local mDNS endpoint).
ASSET_DEV_ENDPOINT_RE = re.compile(
    r"(?:"
    r"(?:https?|wss?)://localhost:\d+"
    r"|\blocalhost:\d+"
    r"|(?:https?|wss?)://127\.0\.0\.1\b"
    r"|\b127\.0\.0\.1(?::\d+)?"
    r"|\b0\.0\.0\.0:\d+"
    r"|(?:https?|wss?)://(?:192\.168\.|10\.\d+\.\d+\.\d+|172\.(?:1[6-9]|2\d|3[01])\.)"
    r"|ngrok|trycloudflare|localtest\.me"
    r"|(?:https?|wss?)://[a-zA-Z0-9._-]+\.local(?::\d+)?\b"
    r"|:879[01]\b"
    r")",
    re.IGNORECASE,
)

CPU_TYPE_NAMES = {
    0x0100000C: "arm64",
    0x0200000C: "arm64_32",
    0x01000007: "x86_64",
    0x0000000C: "arm",
    0x00000007: "i386",
}

FAT_MAGIC = 0xCAFEBABE
FAT_CIGAM = 0xBEBAFECA
FAT_MAGIC_64 = 0xCAFEBABF
FAT_CIGAM_64 = 0xBFBAFECA
MH_MAGIC = 0xFEEDFACE
MH_CIGAM = 0xCEFAEDFE
MH_MAGIC_64 = 0xFEEDFACF
MH_CIGAM_64 = 0xCFFAEDFE
LC_CODE_SIGNATURE = 0x1D
CSMAGIC_EMBEDDED_SIGNATURE = 0xFADE0CC0
CSMAGIC_EMBEDDED_ENTITLEMENTS = 0xFADE7171


def parse_macho_slices(data: bytes) -> list[tuple[str, int, int]]:
    """Return list of (arch_name, offset, size) tuples from a Mach-O or Fat binary."""
    if len(data) < 8:
        return []
    magic_be = struct.unpack_from(">I", data, 0)[0]
    slices: list[tuple[str, int, int]] = []
    if magic_be == FAT_MAGIC:
        nfat = struct.unpack_from(">I", data, 4)[0]
        for i in range(nfat):
            pos = 8 + i * 20
            if pos + 20 > len(data):
                break
            cputype, _sub, offset, size, _align = struct.unpack_from(">IIIII", data, pos)
            slices.append((CPU_TYPE_NAMES.get(cputype, hex(cputype)), offset, size))
    elif magic_be == FAT_MAGIC_64:
        nfat = struct.unpack_from(">I", data, 4)[0]
        for i in range(nfat):
            pos = 8 + i * 32
            if pos + 32 > len(data):
                break
            cputype, _sub, offset, size, _align, _res = struct.unpack_from(">IIQQII", data, pos)
            slices.append((CPU_TYPE_NAMES.get(cputype, hex(cputype)), offset, size))
    elif magic_be in (MH_CIGAM_64, MH_CIGAM):
        cputype = struct.unpack_from("<I", data, 4)[0]
        slices.append((CPU_TYPE_NAMES.get(cputype, hex(cputype)), 0, len(data)))
    elif magic_be in (MH_MAGIC_64, MH_MAGIC):
        cputype = struct.unpack_from(">I", data, 4)[0]
        slices.append((CPU_TYPE_NAMES.get(cputype, hex(cputype)), 0, len(data)))
    return slices


def extract_slice_entitlements(slice_bytes: bytes) -> dict[str, Any] | None:
    """Extract XML entitlements plist from a single Mach-O slice's LC_CODE_SIGNATURE."""
    if len(slice_bytes) < 28:
        return None
    magic_le = struct.unpack_from("<I", slice_bytes, 0)[0]
    magic_be = struct.unpack_from(">I", slice_bytes, 0)[0]
    if magic_le == MH_MAGIC_64:
        endian, header_size = "<", 32
    elif magic_le == MH_MAGIC:
        endian, header_size = "<", 28
    elif magic_be == MH_MAGIC_64:
        endian, header_size = ">", 32
    elif magic_be == MH_MAGIC:
        endian, header_size = ">", 28
    else:
        return None

    if len(slice_bytes) < header_size:
        return None
    ncmds = struct.unpack_from(f"{endian}I", slice_bytes, 16)[0]
    pos = header_size
    for _ in range(ncmds):
        if pos + 8 > len(slice_bytes):
            break
        cmd, cmdsize = struct.unpack_from(f"{endian}II", slice_bytes, pos)
        if cmdsize < 8 or pos + cmdsize > len(slice_bytes):
            break
        if cmd == LC_CODE_SIGNATURE and cmdsize >= 16:
            dataoff, datasize = struct.unpack_from(f"{endian}II", slice_bytes, pos + 8)
            if dataoff + datasize <= len(slice_bytes) and datasize >= 12:
                cs = slice_bytes[dataoff : dataoff + datasize]
                sb_magic, _sb_len, count = struct.unpack_from(">III", cs, 0)
                if sb_magic == CSMAGIC_EMBEDDED_SIGNATURE:
                    for j in range(count):
                        idx_pos = 12 + j * 8
                        if idx_pos + 8 > len(cs):
                            break
                        _btype, boff = struct.unpack_from(">II", cs, idx_pos)
                        if boff + 8 > len(cs):
                            continue
                        bmagic, blen = struct.unpack_from(">II", cs, boff)
                        if bmagic == CSMAGIC_EMBEDDED_ENTITLEMENTS and boff + blen <= len(cs):
                            xml_bytes = cs[boff + 8 : boff + blen]
                            parsed = plistlib.loads(xml_bytes)
                            if isinstance(parsed, dict):
                                return parsed
        pos += cmdsize
    return None


def collect_plist_strings(obj: Any, prefix: str = "") -> list[tuple[str, str]]:
    """Flatten all string values in a plist object for dev-endpoint scanning."""
    out: list[tuple[str, str]] = []
    if isinstance(obj, dict):
        for k, v in obj.items():
            key_path = f"{prefix}.{k}" if prefix else str(k)
            out.extend(collect_plist_strings(v, key_path))
    elif isinstance(obj, list):
        for idx, item in enumerate(obj):
            out.extend(collect_plist_strings(item, f"{prefix}[{idx}]"))
    elif isinstance(obj, str):
        out.append((prefix, obj))
    return out


class Inspector:
    def __init__(self) -> None:
        self.results: list[dict[str, Any]] = []
        self.failures: list[dict[str, Any]] = []

    def check(self, name: str, actual: Any, expected: Any) -> bool:
        ok = actual == expected
        entry = {"name": name, "ok": ok, "actual": actual, "expected": expected}
        self.results.append(entry)
        if not ok:
            self.failures.append(entry)
        if ok:
            print(f"PASS  {name}: {json.dumps(actual, sort_keys=True)}")
        else:
            print(
                f"FAIL  {name}: {json.dumps(actual, sort_keys=True)} "
                f"(expected {json.dumps(expected, sort_keys=True)})"
            )
        return ok

    def note(self, text: str) -> None:
        print(f"      {text}")


def load_plist(path: Path) -> dict[str, Any] | None:
    try:
        data = path.read_bytes()
        parsed = plistlib.loads(data)
        return parsed if isinstance(parsed, dict) else None
    except Exception:
        return None


def inspect_ipa(
    ipa_path: Path,
    *,
    expected_sha: str | None = None,
    upstream_commit: str | None = None,
    phone_only: bool = False,
    ask: bool = False,
    unsigned: bool = False,
) -> tuple[int, list[dict[str, Any]], list[dict[str, Any]]]:
    ins = Inspector()
    if not ipa_path.is_file():
        ins.check("IPA file exists", False, True)
        return 1, ins.results, ins.failures

    size_mb = ipa_path.stat().st_size / 1e6
    print(f"# {ipa_path.name}, {size_mb:.1f} MB")

    with tempfile.TemporaryDirectory(prefix="ipa-inspect-") as tmp:
        root = Path(tmp)
        try:
            with zipfile.ZipFile(ipa_path, "r") as zf:
                zf.extractall(root)
        except zipfile.BadZipFile:
            ins.check("IPA is a valid zip archive", False, True)
            return 1, ins.results, ins.failures

        app = root / "Payload" / "BodyTracker.app"
        if not ins.check("phone app bundle present", (app / "Info.plist").is_file(), True):
            return 1, ins.results, ins.failures

        plugins_dir = app / "PlugIns"
        phone_exts = sorted(p.name for p in plugins_dir.iterdir()) if plugins_dir.is_dir() else []
        ins.check("phone extensions", phone_exts, EXPECTED_PHONE_EXTENSIONS)

        watch_dir = app / "Watch"
        watch_app = watch_dir / "BodyTrackerWatch.app"
        if phone_only:
            ins.check("embedded watch app absent (--phone-only)", watch_dir.exists(), False)
        else:
            watch_apps = sorted(p.name for p in watch_dir.iterdir()) if watch_dir.is_dir() else []
            ins.check("embedded watch app present", watch_apps, EXPECTED_WATCH_APPS)
            watch_plugins = watch_app / "PlugIns"
            watch_exts = (
                sorted(p.name for p in watch_plugins.iterdir()) if watch_plugins.is_dir() else []
            )
            ins.check("watch extensions", watch_exts, EXPECTED_WATCH_EXTENSIONS)

        bundles: list[tuple[str, Path, str]] = [
            ("phone", app, BASE_BUNDLE_ID),
            ("widgets", app / "PlugIns" / "BodyTrackerWidgets.appex", f"{BASE_BUNDLE_ID}.widgets"),
            ("share", app / "PlugIns" / "BodyTrackerShare.appex", f"{BASE_BUNDLE_ID}.share"),
        ]
        if not phone_only:
            bundles.extend(
                [
                    ("watch", watch_app, f"{BASE_BUNDLE_ID}.watchkitapp"),
                    (
                        "watch widgets",
                        watch_app / "PlugIns" / "BodyTrackerWatchWidgets.appex",
                        f"{BASE_BUNDLE_ID}.watchkitapp.widgets",
                    ),
                ]
            )

        parsed_plists: dict[str, dict[str, Any]] = {}

        for name, bundle, expected_id in bundles:
            info = load_plist(bundle / "Info.plist")
            if not ins.check(f"{name} Info.plist parseable", info is not None, True):
                continue
            assert info is not None
            parsed_plists[name] = info

            ins.check(f"{name} bundle ID", info.get("CFBundleIdentifier"), expected_id)
            ins.check(f"{name} minimum OS", info.get("MinimumOSVersion"), EXPECTED_MIN_OS)
            if expected_sha is not None:
                ins.check(f"{name} build SHA", info.get("BTBuild"), expected_sha)
            else:
                bt_build = info.get("BTBuild")
                ins.check(
                    f"{name} build SHA is non-dev hex",
                    isinstance(bt_build, str) and bool(re.fullmatch(r"[0-9a-f]{7,40}", bt_build)),
                    True,
                )

            # Info.plist dev endpoint and ATS checks
            plist_dev_hits = [
                f"{k}={v}"
                for k, v in collect_plist_strings(info)
                if STRICT_DEV_ENDPOINT_RE.search(v)
            ]
            ins.check(f"{name} no dev endpoints in Info.plist", plist_dev_hits, [])
            ats = info.get("NSAppTransportSecurity")
            allows_arbitrary = isinstance(ats, dict) and bool(ats.get("NSAllowsArbitraryLoads"))
            ins.check(f"{name} ATS allows arbitrary loads", allows_arbitrary, False)

            exe_name = info.get("CFBundleExecutable")
            exe_path = bundle / exe_name if isinstance(exe_name, str) and exe_name else None
            if not ins.check(
                f"{name} executable present",
                bool(exe_path and exe_path.is_file() and exe_path.stat().st_size > 0),
                True,
            ):
                continue
            assert exe_path is not None
            exe_bytes = exe_path.read_bytes()

            slices = parse_macho_slices(exe_bytes)
            archs = [a for a, _, _ in slices]
            ins.check(
                f"{name} device architecture (arm64, no x86_64)",
                ("arm64" in archs) and ("x86_64" not in archs),
                True,
            )
            ins.note(f"{name}: {' '.join(archs) or 'unknown'}, {len(exe_bytes) / 1e6:.1f} MB")

            bia_hits = sorted({m.group(0).decode("latin1") for m in BIA_OR_DECLINED_RE.finditer(exe_bytes)})
            ins.check(f"{name} no BIA or HRV identifiers", bia_hits, [])

            hook_hits = sorted({m.group(0).decode("latin1") for m in TEST_HOOK_RE.finditer(exe_bytes)})
            ins.check(f"{name} no test hooks", hook_hits, [])

            exec_dev_hits = sorted(
                {m.group(0).decode("latin1") for m in EXEC_DEV_ENDPOINT_RE.finditer(exe_bytes)}
            )
            ins.check(f"{name} no dev endpoints in executable", exec_dev_hits, [])

            slice_ents = [
                extract_slice_entitlements(exe_bytes[off : off + sz]) for _, off, sz in slices
            ]
            if unsigned:
                ins.check(
                    f"{name} unsigned variant has no embedded entitlements",
                    all(e is None for e in slice_ents),
                    True,
                )
            else:
                all_present = bool(slice_ents) and all(e is not None for e in slice_ents)
                if ins.check(f"{name} embedded entitlements present", all_present, True):
                    first = slice_ents[0]
                    assert first is not None
                    if len(slice_ents) > 1:
                        ins.check(
                            f"{name} entitlements consistent across architectures",
                            all(e == first for e in slice_ents[1:]),
                            True,
                        )
                    ins.check(
                        f"{name} App Group entitlement",
                        first.get("com.apple.security.application-groups"),
                        EXPECTED_APP_GROUP,
                    )
                    if name == "phone":
                        ins.check(
                            "phone HealthKit entitlement",
                            first.get("com.apple.developer.healthkit"),
                            True,
                        )
                        ins.check(
                            "phone HealthKit background-delivery entitlement",
                            first.get("com.apple.developer.healthkit.background-delivery"),
                            True,
                        )
                        ins.check(
                            "phone exact entitlement keys",
                            sorted(first.keys()),
                            [
                                "com.apple.developer.healthkit",
                                "com.apple.developer.healthkit.background-delivery",
                                "com.apple.security.application-groups",
                            ],
                        )
                    else:
                        ins.check(
                            f"{name} exact entitlement keys",
                            sorted(first.keys()),
                            ["com.apple.security.application-groups"],
                        )

        # Phone Info.plist keys
        phone_info = parsed_plists.get("phone", {})
        ins.check("phone UIBackgroundModes", phone_info.get("UIBackgroundModes"), EXPECTED_BG_MODES)
        ins.check(
            "phone BGTaskSchedulerPermittedIdentifiers",
            phone_info.get("BGTaskSchedulerPermittedIdentifiers"),
            EXPECTED_BG_TASKS,
        )
        url_types = phone_info.get("CFBundleURLTypes")
        schemes = (
            url_types[0].get("CFBundleURLSchemes")
            if isinstance(url_types, list) and url_types and isinstance(url_types[0], dict)
            else None
        )
        ins.check("phone URL scheme", schemes, EXPECTED_URL_SCHEMES)

        for key in REQUIRED_USAGE_KEYS:
            val = phone_info.get(key)
            ins.check(f"phone {key} present (>20 chars)", isinstance(val, str) and len(val) > 20, True)

        ins.check("phone BTAccessorySetupEnabled", phone_info.get("BTAccessorySetupEnabled"), ask)
        ins.check(
            "phone NSAccessorySetupKitSupports",
            phone_info.get("NSAccessorySetupKitSupports"),
            ["Bluetooth"] if ask else None,
        )
        if ask:
            ins.check(
                "phone NSAccessorySetupBluetoothCompanyIdentifiers",
                phone_info.get("NSAccessorySetupBluetoothCompanyIdentifiers"),
                ["06D0"],
            )
            ins.check(
                "phone NSAccessorySetupBluetoothNames",
                phone_info.get("NSAccessorySetupBluetoothNames"),
                ["Fitness Scale", "Nutrition Scale"],
            )

        # Extension & Watch Info.plist keys
        widgets_ext = (parsed_plists.get("widgets", {}).get("NSExtension") or {}).get(
            "NSExtensionPointIdentifier"
        )
        ins.check("widgets NSExtensionPointIdentifier", widgets_ext, "com.apple.widgetkit-extension")
        share_ext = (parsed_plists.get("share", {}).get("NSExtension") or {}).get(
            "NSExtensionPointIdentifier"
        )
        ins.check("share NSExtensionPointIdentifier", share_ext, "com.apple.share-services")

        if not phone_only:
            watch_info = parsed_plists.get("watch", {})
            ins.check("watch WKApplication", watch_info.get("WKApplication"), True)
            ins.check(
                "watch WKCompanionAppBundleIdentifier",
                watch_info.get("WKCompanionAppBundleIdentifier"),
                BASE_BUNDLE_ID,
            )
            watch_widgets_ext = (
                parsed_plists.get("watch widgets", {}).get("NSExtension") or {}
            ).get("NSExtensionPointIdentifier")
            ins.check(
                "watch widgets NSExtensionPointIdentifier",
                watch_widgets_ext,
                "com.apple.widgetkit-extension",
            )

        # Bundled web files & Capacitor config
        for rel in REQUIRED_WEB_FILES:
            ins.check(f"bundled file present: {rel}", (app / rel).exists(), True)

        cap_path = app / "capacitor.config.json"
        if cap_path.is_file():
            try:
                cap_cfg = json.loads(cap_path.read_text(encoding="utf-8"))
            except Exception:
                cap_cfg = None
            ins.check("capacitor.config.json parseable", isinstance(cap_cfg, dict), True)
            if isinstance(cap_cfg, dict):
                ins.check("capacitor.config.json appId", cap_cfg.get("appId"), BASE_BUNDLE_ID)
                ins.check("capacitor.config.json webDir", cap_cfg.get("webDir"), "public")
                server_cfg = cap_cfg.get("server")
                has_server_url = isinstance(server_cfg, dict) and bool(server_cfg.get("url"))
                ins.check("capacitor.config.json has dev server.url", has_server_url, False)
                cap_dev_hits = STRICT_DEV_ENDPOINT_RE.findall(json.dumps(cap_cfg))
                ins.check("capacitor.config.json has no dev endpoints", cap_dev_hits, [])

        # Web entry & bridge dev-endpoint checks
        for rel in ("public/index.html", "public/bridge.js"):
            p = app / rel
            if p.is_file():
                hits = sorted(set(STRICT_DEV_ENDPOINT_RE.findall(p.read_text(encoding="utf-8", errors="replace"))))
                ins.check(f"{rel} has no dev endpoints", hits, [])

        # Bundled JS assets dev-endpoint check
        assets_dir = app / "public" / "assets"
        asset_dev_hits: list[str] = []
        if assets_dir.is_dir():
            for js_file in sorted(assets_dir.glob("*.js")):
                text = js_file.read_text(encoding="utf-8", errors="replace")
                for m in sorted(set(ASSET_DEV_ENDPOINT_RE.findall(text))):
                    asset_dev_hits.append(f"{js_file.name}:{m}")
        ins.check("public/assets JS bundles have no dev endpoints", asset_dev_hits, [])

        # Upstream pinned commit check
        version_path = app / "public" / "version.txt"
        if version_path.is_file() and upstream_commit:
            ins.check(
                "web bundle matches pinned upstream commit",
                version_path.read_text(encoding="utf-8").strip(),
                upstream_commit.strip(),
            )

        # Service worker & provisioning profile checks
        public_dir = app / "public"
        sw_files = (
            sorted(
                p.name
                for p in public_dir.iterdir()
                if p.is_file() and re.match(r"^(sw|registerSW|workbox-.*)\.js$", p.name)
            )
            if public_dir.is_dir()
            else []
        )
        ins.check("no service worker bundled", sw_files, [])
        ins.check(
            "embedded provisioning profile present",
            (app / "embedded.mobileprovision").exists(),
            False,
        )

        fw_dir = app / "Frameworks"
        frameworks = sorted(p.name for p in fw_dir.iterdir()) if fw_dir.is_dir() else []
        ins.note(f"frameworks: {frameworks if frameworks else 'none'}")

    total = len(ins.results)
    failed = len(ins.failures)
    passed = total - failed
    if failed:
        print(f"FAILED ASSERTIONS ({failed} of {total}):")
        for f in ins.failures:
            print(
                f"  - {f['name']}: {json.dumps(f['actual'], sort_keys=True)} "
                f"(expected {json.dumps(f['expected'], sort_keys=True)})"
            )
        print(f"SUMMARY: FAIL ({passed}/{total} passed, {failed} failed)")
        return 1, ins.results, ins.failures

    print(f"SUMMARY: PASS ({passed}/{total} assertions passed)")
    return 0, ins.results, ins.failures


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Static IPA inspector (cross-platform, stdlib only).")
    parser.add_argument("ipa", type=Path, help="Path to the .ipa file to inspect")
    parser.add_argument("--expected-sha", default=None, help="Expected BTBuild short SHA")
    parser.add_argument(
        "--upstream-commit",
        default=None,
        help="Expected pinned commit in public/version.txt (defaults to web/UPSTREAM_COMMIT if present)",
    )
    parser.add_argument("--phone-only", action="store_true", help="Expect phone-only IPA without Watch app")
    parser.add_argument("--ask", action="store_true", help="Expect AccessorySetupKit enabled variant")
    parser.add_argument("--unsigned", action="store_true", help="Expect unsigned IPA without embedded entitlements")
    parser.add_argument("--json-out", type=Path, default=None, help="Optional path to write JSON assertion report")
    args = parser.parse_args(argv)

    upstream_commit = args.upstream_commit
    if upstream_commit is None:
        default_commit_file = Path(__file__).resolve().parent.parent / "web" / "UPSTREAM_COMMIT"
        if default_commit_file.is_file():
            upstream_commit = default_commit_file.read_text(encoding="utf-8").strip()

    code, results, failures = inspect_ipa(
        args.ipa,
        expected_sha=args.expected_sha,
        upstream_commit=upstream_commit,
        phone_only=args.phone_only,
        ask=args.ask,
        unsigned=args.unsigned,
    )
    if args.json_out is not None:
        args.json_out.write_text(
            json.dumps({"ipa": str(args.ipa), "ok": code == 0, "results": results, "failures": failures}, indent=2)
            + "\n",
            encoding="utf-8",
        )
    return code


if __name__ == "__main__":
    sys.exit(main())
