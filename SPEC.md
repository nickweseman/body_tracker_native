# Body Tracker Native — Spec

Status: DRAFT for Nick review, 2026-12-29, after one adversarial checker
round (Appendix C). Muse is spec-only (Nick, 2026-12-29); build is
his building agent's, implementing the whole thing with Nick checking
at the end (§11). Go-ahead given 2026-12-29 11:21 CT.
Companion to `lift-log-native-spec.md`; same conventions: vetoable defaults,
binary acceptance criteria, UNVERIFIED labels.
Revision (Nick, 2026-12-29): agent implements the WHOLE thing (Phases
0–3) in one continuous build and Nick checks everything at the end. No
phase waits on Nick; every former gate is an agent checkpoint with a
pre-built fallback branch (§11). Nick's total device time is honestly
~2–3 hours, all of it at the end check, zero mid-build.

## Goal

Native iPhone + Apple Watch companion for Body Tracker
(the custom domain, PC-hosted) that:

1. Captures Bluetooth scale readings without rituals: body scale (ESF-551)
   auto-captured in background when possible; food scale (ESN00) live grams
   in-app, killing the Bluefy fullscreen/tab ritual.
2. Reads and writes Apple HealthKit properly — per-entry nutrition and
   weight out; VeSync weight catch-up, steps, sleep, RHR, workouts in —
   replacing the declined Shortcuts bridge (Phase 12) entirely.
3. Puts remaining kcal/protein (planned-inclusive, weekly-budget-aware)
   where Nick looks: widget, Lock Screen, Control Center/Action Button,
   watch complication.
4. Keeps the existing backend as source of truth. PWA, MCP connectors
   (Muse/ChatGPT/Gemini/Claude), and PC scale listener keep working
   throughout; native is an additional client, never a migration.

## Recommendation up front

**Separate app, Capacitor phone + custom Swift plugins, SwiftUI watch.**
Body Tracker ships as its own bundle (`com.nickweseman.bodytracker`),
wrapping the existing 5-tab web UI in Capacitor (matching Lift Log's major
version), with in-repo Swift plugins for HealthKit sync, CoreBluetooth
scale capture, widget/App Group bridge, and Keychain secure store. Watch,
widgets, controls, App Intents are native targets. Combined-with-Lift and
full-SwiftUI are rejected for v1 with explicit revisit triggers (§2).

Daily pains in order: (a) Bluefy for food-scale grams — every cooking
session; (b) no HealthKit bridge since Shortcuts were declined, so weight
catch-up and nutrition-out don't happen; (c) PC listener as single point
of failure for weigh-ins. Native fixes all three; (c) is redundancy, not
rescue — the PC listener already captures at home.

## 1. Constraints from current state (ground truth, compressed)

- Backend: PC-hosted, Cloudflare Tunnel + Access PIN on host, bypass on
  `/mcp`, `/.well-known/*`, `/oauth/*`, `/v1/*`; bearer API on
  `/v1/tools/<tool>`. MCP live in four AI clients. PWA auth is Access PIN +
  app-login cookie (native auth differs, §2.2 audit, §9 item 1).
- Food: big flat icons, usuals, saved meals, repeat-yesterday, quick-add,
  planned vs eaten, Sun–Sat weekly budget headline, goals 2,400–2,800 kcal
  / protein ≥180 g / fat 45–75 g / net carbs 300–350 g, meal slots
  12–1/1–4/4–6/6–12 with default times 11 AM/3/5/7 PM. Barcode chain own
  → FatSecret → USDA → Open Food Facts; label capture (Gemini) and
  whole-meal photo scan exist; voice logging exists (in-app + Shortcut
  endpoint, exact-ID resolution, new-food approval, auto-commit + 8 s
  Undo). FatSecret attribution snippet required on every surface showing
  FatSecret content — native search results included; watch shows only
  Nick's own usuals, no FatSecret content, no snippet needed there.
- Semantics: label calories; net carbs = total − fiber − allulose − sugar
  alcohols × factor. Activity never adjusts eating targets; adaptive
  maintenance is read-only display. Watch burn overcounts ~400 kcal/day.
  Sleep trusted as first-asleep→final-wake interval, stages distrusted.
- Scales: ESF-551 body scale via PC listener → `POST /v1/scale/reading`
  (origin `scale`, 140–210 lb filter, 5-min dedupe, impedance stored,
  BIA never displayed). No buffered offline readings for non-VeSync
  listeners (proven Dec 15); VeSync→Apple Health is catch-up. ESN00 food
  scale via Bluefy Web Bluetooth only; decoder + tests in
  `packages/shared/src/foodScale.ts`; live grams auto-fill Amount, hold on
  lift-off, pause on manual edit.
- Weigh-ins: multi-row, per-row delete, canonical = literal lowest-of-day
  (Phase 14). ~6–7 AM fasted accurate; other times clothed, flagged,
  deletable. Nick deletes weigh-ins he doesn't want counted.
- HealthKit today: `POST /v1/health/import`, `GET /v1/health/export`
  (daily totals), `health_metrics` (steps, active_kcal, sleep_min,
  resting_hr, workout), origins, `weights.external_id`, dedupe + loop
  prevention, scale/app wins conflicts, CSV/XML importers. Apple Health
  is bodyweight source of truth for dashboards.
- Signing: free Personal Team, WatchBridge, 3 slots, 10 App IDs expiring
  after 7 days (rolling weekly consumption, §10), 7-day profiles, watch =
  manual weekly reinstall. Lift Log = slot 1. $99 deferred until Lift Log
  used on wrist. iPhone 16 Plus, Watch SE 3, iOS/watchOS 27.

## 2. Architecture decisions

### 2.1 Separate vs combined Lift+Body — SEPARATE for v1

Combined case: one slot instead of two, one weekly reinstall, one watch
app, shared HealthKit/BLE/auth, cross-domain Today. Rejected for v1:

1. Main benefit is contingent on staying free-signed; $99/yr (decision
   already deferred, not rejected) removes slots and ritual entirely.
   Don't pay permanent coupling to optimize a regime that may end in weeks.
2. Lift Log is not device-proven (unmerged branch, USB pairing unresolved
   Dec 29). Separate bundles fail separately while both are unproven.
3. Release coupling: every Body change re-tests the gym rest-timer path.
4. IA collision: 5 Body tabs + Lift session structure = redesign of both,
   to be driven by observed use, not guessed (demo-mode lesson).

Merge-later cost, stated honestly (checker M11): merging into
`com.nickweseman.liftlog` loses Body's container, outbox, Keychain token,
App Group, widget config, watch app; HealthKit source changes (re-auth,
old samples stay under old source, sync-ID dedupe restarts); BLE pairing/
AccessorySetupKit authorization is per-app (re-pair both scales); two
backends (Pages vs PC) and two web UIs remain two. It is a migration with
a checklist, not a shell change. Shared conventions (§9 item 6) reduce it;
they don't erase it.

Costs of separate: 2 of 3 slots; two weekly reinstalls while free
(stagger expiry days); duplicated plumbing unless conventions shared.
**Merge trigger:** any two of — still free-signed after ~2–3 months with
double-ritual friction; third slot needed; cross-domain Today would be
daily entry; watch food + lift logging both daily.

### 2.2 Capacitor vs SwiftUI vs hybrid — CAPACITOR + custom Swift, reuse audit by agent

Capacitor matching Lift Log's major (7 is end-of-support Jun 2026; 8
maintenance to May 2027; 9 active Nov 2026 — match Lift, don't add a
second toolchain). Bundled web assets, not remote pages. Native Swift
regardless for HealthKit background sync, BLE restoration, widgets,
controls, intents, watch — so in-repo custom plugins: `HealthPlugin`,
`ScalePlugin`, `WidgetBridgePlugin`, `SecureStorePlugin`.

Plugin census, complete this time (checker M6): official
`@capacitor/health-fitness` exists with background-delivery support, but
its documented API has no dietary types, anchored queries, deletes, or
sync IDs — the four things §5–§6 need — so custom HealthPlugin stands,
now for stated reasons. Official `@capacitor/barcode-scanner` exists;
use it (barcode effort drops to S, §8). Community: `@perfood/
capacitor-healthkit` stale (Capacitor 4 era); `@capgo/capacitor-health`
active but dietary protein marked Android-only, no documented
background/anchored API; `@capacitor-community/bluetooth-le` documents
background mode but no state restoration. None for core paths.

**Reuse audit is agent work in Phase 0/1, not an assumption and not a
Nick gate** (checker M5). Agent proves each item itself (simulator,
contract tests, asset pipeline); any item that fails gets its native
replacement built in the same pass — the build continues either way.
Bundled wrap of a backend-hosted app must prove, with a checklist in the
repo: bearer-token injection into the web fetch layer (replacing Access
PIN + app-login cookie); CORS from `capacitor://localhost` origin to
the custom domain; relative icon/pack-shot URL resolution; FatSecret
attribution surface; camera/mic in WKWebView (scanner, hold-to-talk) or
native replacements; label/meal photo file upload; service-worker
removal in native build; asset pipeline calorie_tracker →
body_tracker_native with version stamp shown in Settings (stale-bundle
problem must be visible, Dec 19 lesson). B1/B6 acceptance requires audit
items checked, not just "log works."

Multi-process data model (checker M5): outbox DB lives in the App Group
container (SQLite), schema owned/migrated by phone app only; widget/
control intents (extension process) write outbox rows + read snapshot
JSON, never open/migrate main DB; share extension writes image+job files
to App Group queue; HealthKit background drain runs in native Swift
without WebView/JS; watch has own lightweight store/outbox. Keychain
access group shared app+widget+share (extensions do need the token for
intent sync — §9 item 1); watch gets no backend token (phone relays).

SwiftUI rewrite rejected v1 (~3–8 wks to parity, planning estimate
UNVERIFIED; two UIs forever unless web demoted; agent weakness is exactly
signing/background/HealthKit/BLE device behavior, paid either way).
Revisit trigger: native quick-log/watch/background become primary and web
is demoted to admin, or Capacitor ceilings block a headline feature.
Hybrid (native Today + WebView deep) rejected: two nav models, cookie
sync between HTTPCookieStorage and WKWebsiteDataStore (not shared),
Access redirects — most of SwiftUI's cost plus plumbing. Capacitor
guardrails: no service worker in native; durable data in native SQLite,
never localStorage/IndexedDB (evictable); safe-area owned once in CSS;
keyboard resize-none + measured shrink.

### 2.3 Bundle IDs and App ID budget

- `com.nickweseman.bodytracker`, `.widgets`, `.watchkitapp`,
  `.watchkitapp.widgets`. Share extension target created only in Phase 3
  (creating it now burns an App ID now — checker M11).
- App Group `group.com.nickweseman.bodytracker`, resolved at runtime
  (signers may rewrite group IDs; hard-coding yields blank widgets).
- App IDs: Body 4 (5 with share). Lift Log 3–4 depending on whether its
  complication is a separate target (its spec says "if separate" —
  verify actual). Total 7–9 of 10, **consumed every week** as IDs expire
  after 7 days; spare capacity for test IDs is 1–3, forever, while free.
  No bundle-ID churn, no throwaway test apps.
- Slots: Body = 2 of 3. Extensions expected App-ID-only; UNVERIFIED in
  WatchBridge accounting — recorded at end-check install.
- Repo: new public `body_tracker_native` (free macOS CI minutes; pin
  Xcode/Node versions, expect runner queues — Lift's first Mac CI waited
  15 min with no runner; fallback is local Mac/laptop build documented in
  README). Public-repo hygiene: frame fixtures redacted (no scale MAC/
  manufacturer payloads), no usuals/screenshots with food data, no tokens.

## 3. Platform facts (sourced; agent proves what's scriptable, device proof at end check)

HealthKit/App Groups/Keychain Sharing/Background Modes appear in the free
column of Apple's capability table per multiple independent 2026
transcriptions, with Sep–Dec 2026 device reports of free-team profiles
carrying healthkit + background-delivery entitlements. One project reports
the exact Xcode error "Personal development teams do not support the
HealthKit capability." **Headline matched to evidence (checker nit):
probably available free; the re-signer is the risk; end-check A3 decides.**
Clinical health-records access fails free — never request it. Paid-only:
APNs push, iCloud, Sign in with Apple, Associated Domains, App Attest
(probably). Consequences: no push of any kind; local notifications and
locally-updated surfaces only; sync correctness never depends on
background execution. App Intents need no Siri entitlement (SiriKit does;
spec intents, never SiriKit). Widgets/controls/share/Face ID/local
notifications: no special entitlement identified; all UNVERIFIED via
WatchBridge until end-check install.

Data survival: install-over same Team+bundle preserves container,
Keychain, App Group, widgets, notifications, TCC. Different Team ID
(P12 revoke replacement; free→paid continuity UNVERIFIED) forces
delete+reinstall: container lost, Keychain orphaned, group effectively
lost if rewritten, widgets/notifications lost. HealthKit samples survive
everything; authorization persistence across delete+reinstall UNVERIFIED
(expect re-prompt). Design rule: local state disposable-or-exportable;
canonical data in backend + HealthKit; export/backup ships Phase 1 (§8),
before data is at risk, not Phase 2.


## 4. Bluetooth scales

### 4.1 ESF-551 body scale — protocol

Proprietary GATT-notify; not advertisement-broadcast, not SIG Weight
Scale Service (0x181D). Advertisement: manufacturer data, company ID
1744, MAC, model code (ESF-551 = 1, 2; Japan 12) — verified. No weight
in advertisement per parsers. **UNVERIFIED:** service UUID in
advertisement/scan-response (decides background-scan possibility),
advertising interval/duration (manual auto-off 5/10/30 s). Session:
connect → subscribe notify `0000fff1` → 22-byte frames. Frame layout per
`etekcity_esf551_ble` protocol.py — weight grams, impedance ohms when
barefoot-contact byte set, stable-flag byte marks final frame, earlier
frames are settling stream — **exact byte offsets UNVERIFIED from cited
sources until frame corpus** (checker nit: link file/lines in
repo README once captured). No HR, no timestamp, no user slot, no
stored-record drain (matches Dec 15 test). No handshake needed. **Never
write in capture path** (unit-write drops link on some variants).
Single-connection contention: VeSync ∥ PC listener ∥ phone race; winner
delivers, dedupe (§4.4) absorbs duplicates, missed capture is silent —
hence §4.3.

### 4.2 Background capture — pending connect + AccessorySetupKit behind flag

Background scanning is wrong here: must specify advertised service UUIDs,
duplicates coalesced, interval stretches backgrounded, impossible if no
service UUID advertised, wake window possibly 5–30 s.

Design: `bluetooth-central` + state restoration (stable restore ID,
manager created every launch) + pending `connect()` to previously paired
peripheral (never times out, completes on advertisement in range,
re-issued on disconnect to re-arm). Minimal connect path: cached UUIDs,
discover only those, no reads/writes — must subscribe before final frame.
**UNVERIFIED:** late-subscribe yield (connect after stabilization, before
step-off); final-frame repeat count. Device yield measured at end
check; capture code handles both outcomes either way.

Relaunch rules corrected (checker M6/e1, TN3115 note 5): suspended →
activated; system-terminated/crashed → relaunched; restarted → after
first unlock. **Force-quit and Control Center Bluetooth toggle: starting
iOS 26, only AccessorySetupKit-setup accessories relaunch the app;
non-ASK apps are not relaunched.** Settings Bluetooth toggle: no
relaunch. Therefore AccessorySetupKit is not an experiment — it is the
only path to force-quit/toggle survival. Agent builds BOTH paths in the
one implementation: pending-connect core (default) plus ASK setup
(descriptor matching company 1744 + name/manufacturer blob, pairing
migration, ESN00 permission interaction) behind a feature flag, default
off. Picker UX in the scale's short wake window and free-signing
behavior can only be proven on device, so they are end-check items;
flipping the flag is config, not a rebuild. Outcomes at end check: ASK
works → flag on for ESF-551; ASK fails/picker can't find scale → flag
stays off, spec assumption stands (force-quit = dead until reopen) with
§4.3 honesty. Design never silently assumes ASK.

Watch is not scale hub: watchOS background BLE budget ~5 timely
alerts/scans/24 h (WWDC22; current UNVERIFIED), seconds of runtime,
possibly charging at weigh-in. Phone captures; watch displays (§7).
Battery cost of armed pending-connect UNVERIFIED; measure after end check.

### 4.3 Armed state — inferred, labeled inferred

iOS does not tell the app it was force-quit, and profile-expired means no
card renders at all (checker M10). So the scale card shows a persisted
state machine with honest labels: "Armed — paired, Bluetooth on,
permission granted, pending connect issued HH:MM" vs "Capture may be
off — last armed HH:MM; open app to re-arm" with the one fixing action
(reopen / enable Bluetooth / grant permission / pair). Inferred states
say "may." Last capture time + source (phone/PC/VeSync) alongside.
Foreground "weigh now" (app/widget/control deep link) shows live settling
weight — deliberate path when not armed. Notifications about disarmed
state: opt-in only, default off (§8).

Shared central manager: ESF-551 pending-connect and ESN00 foreground
session share one CBCentralManager/restore ID. Rules: ESN00 session
never cancels ESF-551 pending connect; ESF-551 connect completing during
cooking is captured silently in background (no UI interruption); ESN00
disconnect/sleep mid-cook shows reconnect state in Amount field, holds
last grams, never zeroes a typed amount.

### 4.4 Dedupe, quarantine, canonical weight

- Frame dedupe: identical final dropped until settling frame intervenes.
  Weigh-in dedupe: same weight ±0.1 lb within ~3 min collapses for
  display/canonical; raw events retained. Cross-source: existing backend
  5-min window + external ID/origin; first writer wins.
- Household filter: 140–210 lb outer band stays (settings, not constants;
  out-of-band count shown in diagnostics so a future cut/bulk reading
  outside band is visible). Inside band, readings outside Nick band
  (recent median ±7 lb default) go to **quarantine**: stored unassigned,
  excluded from canonical/trends/HealthKit, **auto-deleted after 7 days
  unclaimed** (not an indefinite household profile — checker M7), no
  notification by default (badge in app/watch only; notification opt-in).
  Never nearest-assign. Known limits stated: if another household member is within ±7 lb of
  Nick, filter cannot distinguish — quarantine is plausibility, not
  identity. Lockout guard: median computed from accepted readings;
  quarantined readings claimed by Nick update median immediately; if
  ≥3 quarantined readings cluster within 1 lb of each other, card prompts
  "weight moved? widen band" instead of silently locking out a real
  bulk/cut shift. Band auto-widens with accepted trend slope.
- Canonical: literal lowest-of-day among accepted readings (Phase 14
  rule stands). Statistical honesty (checker M7): minimum is an order
  statistic — more readings/day biases canonical downward and varying
  readings/day biases trend slope. Mitigations, not rule change:
  erroneous-low guard (reading >3 lb below 7-day median flagged
  confirm-before-canonical, still stored); readings-per-day shown
  alongside canonical in Trends; maintenance dashboard already uses
  regression on capped weigh-ins with EMA display-only. Morning 5–9 AM
  badge "fasted window"; clothed readings time-badged only, never
  auto-deleted/excluded. Nick's delete always wins.
- Timestamp: phone receipt of final frame; lag UNVERIFIED, end check
  measures display-stable vs logged.

### 4.5 ESN00 food scale — foreground live grams, kitchen workflow complete

Port decoder + 6 unit tests from `foodScale.ts`. Behavior parity plus
the kitchen pains checker M10 named: **tare/container workflow** (zero
with container, negative weights displayed not clamped, container weight
remembered per session), **unit g/oz toggle** (Nick logs oz sometimes;
display follows entry unit, stored grams canonical), **stability
indicator** (settling vs stable grams visually distinct; auto-fill only
on stable or held value), sleep/reconnect mid-cook (§4.3). No background
mode. Success = Bluefy shortcut deleted (cutover §12).

Parser provenance: ESF-551 from PC listener wrapping `etekcity-esf551-ble`
(MIT; port logic, no GPL code from openScale/ble-scale-sync); ESN00 from
`foodScale.ts`. Swift unit tests on redacted frame fixtures
(barefoot/socks, settling, final repeat, step-off, tare/negative).

### 4.6 Fallback chain, PC listener fate

Redundancy with dedupe, not a managed chain: phone ∥ PC listener ∥
VeSync→HealthKit catch-up ∥ manual (phone + watch manual entry, §7).
**Keep PC listener** (vetoable): zero marginal cost, covers phone
dead/force-quit/expired-profile; contention loss harmless. Retire only
on evidence of mutual missed captures or Nick's say-so. Failure modes all
surface in armed card/diagnostics: Bluetooth off, permission denied,
force-quit (inferred), out of range, contention loss (source badge),
profile expired (PWA/PC carry on), scale batteries (days-since-capture).

## 5. HealthKit write matrix

Phone sole writer; watch queues to phone (§7). **Flat per-entry samples**
default. Correlation honesty (checker e4): Apple guidance says use
HKCorrelation for food data; draft's crash/delete claims were unsourced.
Correlation write/display/delete tested on device at end check; flat ships
unless correlation proves clean *and* displays better in Health app.
Per-entry over daily-total: meal timing, granular edit/delete; never
both (cumulative types sum; HealthKit doesn't dedupe across sources).

### 5.1 Types written

| Data | Type | Notes |
|---|---|---|
| Eaten entry kcal/protein/fat/fiber | `dietaryEnergyConsumed`, `dietaryProtein`, `dietaryFatTotal`, `dietaryFiber` | Label calories as logged |
| Eaten entry carbs | `dietaryCarbohydrates` | **Total carbs, never net**; fiber separate; net is Body Tracker derivation. Writing net double-subtracts for every other reader. Legacy net-only entries: write known fields, mark partial in ledger, never back-derive total |
| Sugar/sodium | `dietarySugar`/`dietarySodium` | **Default OFF** (checker M1: partial data = silent undercount + extra auth toggles). Opt-in only with completeness gating (write only days/entries where source data present, marked partial otherwise) |
| Accepted weigh-in | `bodyMass` | Each accepted reading; quarantine excluded until claimed |
| Waist | `waistCircumference` | **Default OFF / app-only** (Phase 12 decision stands; checker M1). Nick opts in explicitly. Entry UI exists either way (§8) |
| Caliper/BIA/lean/BMI/height/water/caffeine | — | Never written. BIA rule §5.3; height static, no value; water/caffeine not tracked, caffeine data declined as unreliable |

Planned never writes. Quick-add writes (estimate; HealthKit has no
estimate flag; omit `HKMetadataKeyWasUserEntered` rather than set false —
checker nit). Sample timestamps (checker M3): start=end instant =
entry's eaten timestamp if recorded, else meal-slot default time
(11/3/5/7) on entry date in phone timezone; planned→eaten transition
uses eaten date + slot default, **not** transition wall-clock (breakfast
marked eaten 9 PM lands at breakfast time); backdated entries land on
their date; timezone stored with entry, travel doesn't move past
samples. Weigh-in timestamp = receipt (§4.4) or manual-entry time.

### 5.2 Identity, pending-ops queue, edit/delete from anywhere

Sync ID `bodytracker:<entryUUID>:<type>`, sync version = entry revision
(backend adds revision field, §9). Same ID + higher version replaces;
retries idempotent; own-source scoped.

**Server-side pending-HealthKit-ops queue** (checker M3): most edits
aren't native-originated (PWA, MCP ×4, voice endpoint, desktop deletes).
Backend records op (entry/reading UUID, revision, write/delete) on every
mutation; phone drains on launch/foreground/background wake, writes/
deletes samples, acks ledger. HealthKit converges after next phone-app
open; diagnostics shows pending ops count + oldest age. Ordering:
backend commit → op queued → phone writes → ledger ack. HealthKit
failure never blocks logging.

Delete: own samples only; revoked share permission blocks deletion —
surface state. Deleted-in-Health handling (checker M13): if Nick deletes
a Body Tracker sample in Health app, anchored query reports it; ledger
marks deleted-externally and **does not resurrect** unless entry is
edited (new revision rewrites). If Nick deletes a VeSync weight in
Health, backend row is tombstoned against reimport, not silently kept
as canonical. Anchor loss (reinstall/team change): full re-scan dedupes
weights by external_id; aggregates recompute by date upsert (§6);
ledger reconciles should-be vs found, reports diff, rewrites only
missing-with-pending-op, never bulk-resurrects externally deleted.

Backfill: default none, cutover-forward only. Explicit action with
dry-run counts if Nick wants weight continuity; nutrition backfill
warns duplicate-vs-VeSync-era and irreversibility (bulk delete only via
Health app).

### 5.3 BIA hard rule

No BIA display anywhere (app/widget/watch), no bodyFat/lean/BMI write,
no BIA read/import (§6), impedance parsed only as existing backend
storage already keeps it. Caliper BF% app-only, never averaged with BIA.
VeSync's own BIA/BMI HealthKit write is turned off at cutover (§5.4
checklist) — Nick doesn't want it at all, including from VeSync.

### 5.4 One-writer cutover (acceptance item, not footnote)

Before native nutrition writes enable: diagnostic lists other
dietary/bodyMass sources. Three states, never conflated (checker M12):
**writers found** (list, Nick confirms off/accepts double-count),
**none found**, **cannot see** (read denied/limited — empty ≠ none;
write stays off until Nick resolves or explicitly accepts blind).
Lookback: full authorized history source list, not 14 days (dormant
writer reactivating is the failure). VeSync checklist at cutover:
nutrition write off, body-fat/BMI write off, weight write off by a named
date (proving-period duplicates dedupe in Body Tracker but duplicate in
Health app/other readers — shown, not hidden).


## 6. HealthKit read matrix + aggregation rules

Auth staged (checker should-fix): first request = write nutrition/weight
only; read types requested in second step with scripted toggle list for
Nick; purpose strings per direction. Read denial invisible by design —
UI: "no data returned," never "permission denied"; limited-history
authorized-from date shown in diagnostics.

Mechanism: anchored queries detect *what changed*; aggregation computes
*values*. Background delivery (observer + entitlement, completion always
called — three misses stops updates) is best-effort wake; **anchor
reconciliation on every foreground launch is correctness**. Frequency is
a ceiling (steps hourly-capped iOS). Force-quit stops background starts.

Aggregation (checker M2 — raw-sample summing double-counts iPhone+Watch
overlap):
- Steps/active/basal: anchored query marks dirty dates →
  `HKStatisticsCollectionQuery` cumulative sum per day (Health's own
  source-merged total) → upsert `health_metrics` by (date, type).
  Acceptance compares to Health app daily totals.
- Sleep: category samples; asleep values only (inBed excluded); merge
  overlapping sources; night = first-asleep→final-wake interval,
  duration = asleep sum within interval; naps recorded separately, not
  merged into night; matched by start date in 3-day window (existing
  report logic); upsert by night start date.
- RHR: daily value = latest sample that day (Watch computes RHR itself;
  don't average its outputs); upsert by date.
- Workouts: dedupe phone/watch duplicates by (start, activity type,
  duration ±60 s); training-day marking + Lift cross-check; upsert by
  workout UUID/external ID.
- Weight catch-up: non-own bodyMass samples → weights origin
  `vesync`/`apple_health`, external_id = sample UUID, existing
  dedupe/conflict rules (scale/app wins).

| Type | Read | Use | Upload |
|---|---|---|---|
| bodyMass (non-own) | Yes | VeSync catch-up, gap fill | weights |
| stepCount | Yes | Trends; maintenance avg-steps context | health_metrics |
| active+basal energy | Yes | Trends only, labeled ~400 kcal overcount; **never adjusts targets** | health_metrics |
| sleepAnalysis | Yes | Interval+duration; stages ignored | health_metrics |
| restingHeartRate | Yes | Trends context (~53 baseline) | health_metrics |
| workouts | Yes | Training-day marking; missing-Lift-session surfacing | health_metrics |
| HRV SDNN/RMSSD | **No** | Cut (checker M1): no decision it changes; new-biometric pattern declined Dec 15 | — |
| Raw heartRate, respiratory, SpO2, wrist temp | No | No concrete use; other biometrics declined | — |
| Body fat/lean/BMI | **No** | BIA rule | — |
| Dietary (other sources) | Diagnostic | One-writer check §5.4 only | No |
| Medications API | No | Cut with supplement check-off (declined-adjacent; Nick can raise) | — |
| Workout write (Lift) | No | Lift spec: HealthKit out. Cross-referenced, not a gap | — |

Uploads go to Nick's PC backend; dashboards already consume
`health_metrics`. **MCP exposure explicit (checker M14):** uploaded
sleep/RHR/workout data becomes readable via existing MCP tools in four
AI clients, same as steps today. Default: yes, consistent with existing
health_metrics; Nick can veto per-type upload (on-device display only).
Existing import/export endpoints + CSV/XML importers stay; native writes
never use daily-total export.

## 7. Surfaces: widget, control, intents, watch

### 7.1 Remaining-numbers semantics (defined once, used everywhere)

Checker M4: glance numbers must not lie on planned days.
- Eaten remaining = daily guide − eaten. Planned-inclusive remaining =
  guide − eaten − planned. Surfaces show planned-inclusive as headline
  with eaten-only secondary when planned > 0 ("1,240 left · 1,850 before
  planned"). Protein remaining likewise, floor 0.
- Daily guide from weekly budget: guide = clamp(weekly_remaining_kcal /
  days_remaining_in_week_including_today, 2,400, 2,800) — vetoable
  formula, caps are goal range; if weekly remaining is exhausted, guide
  shows floor with "week blown — make-up math in app," never a punitive
  sub-floor number (blown-day give-up pattern is why weekly headline
  exists). Protein guide = 180 g floor daily, not weekly-averaged.
- Week = Sun–Sat in phone timezone; backend stores entry date + timezone;
  travel: entries keep their local date, week boundary follows phone.
  Midnight rollover: widget timeline precomputed entries for rollover +
  week reset; snapshot carries date + revision, stale snapshot labeled.
- Capture-path slot/date assignment (widget/watch/intent/voice/quick):
  date = today phone-local (00:00–04:59 logs prompt date choice on phone,
  default yesterday for Snacks slot — vetoable); slot by existing windows
  12–1/1–4/4–6/6–12; amount default = last logged amount for that food,
  else pinned amount, else serving; shown before confirm on watch/widget
  where UI allows, Undo always available on phone.

### 7.2 Phone surfaces

Widget/Lock Screen: protein + kcal remaining (planned-inclusive), fat
and net-carb remaining on medium widget (two of four goals shouldn't be
invisible — checker should-fix), weekly budget bar, last weigh-in,
updated-time. App Group JSON snapshot; timeline precomputed for
midnight/week rollover; reload on log (budget ~40–70/day is guidance
UNVERIFIED). Interactive buttons: log preset, repeat last meal,
planned→eaten one-tap (higher value than barcode — checker), open
scanner, open voice. No generic "+10 g protein."
Control Center control + Action Button: voice log (default) or scanner;
Nick's button, changeable. App Intents: log preset, log food text, log
weight, today totals, planned→eaten; background intent writes outbox
first, short sync attempt, returns on local commit; Siri phrases need
app name + known entities (arbitrary amounts unreliable — voice pipeline
is arbitrary-food path); Siri AI tool intents deferred (availability
UNVERIFIED, can disable classic shortcuts). Spotlight: usuals/foods
search → log. Share extension (Phase 3): photo → App Group queue → app
processes via existing whole-meal scan; extension returns fast, never
blocks share sheet, downsamples first. Haptics: log success, duplicate
scan, capture confirm. Face ID: opt-in, history/settings only, never
blocks quick-log. Notifications: **default all off**; opt-in failure
alerts only (quarantine, sync dead-letter, disarmed >24 h). No protein-
pace, no weigh-in nagging, no substitute notices.

### 7.3 Watch

Complication + Smart Stack: protein remaining primary, kcal remaining,
last weigh-in; circular/rectangular/inline/corner; tap-to-open
(interactive complication buttons UNVERIFIED watchOS 27). Smart Stack
relevance: morning weigh-in, usual first meal, evening check — no
eating-window relevance (declined, checker M1). Quick-log usuals with
synced-at timestamp + version (stale list labeled; amount defaults §7.1),
repeat-yesterday, repeat-last-meal (last eaten meal slot today, else
yesterday same slot — defined), planned→eaten one-tap, undo last watch
log, voice via system dictation → text → phone → existing pipeline
(exact IDs, approval on phone), weigh-in glance + quarantine badge,
**manual weight entry** (away-from-home fallback, checker should-fix).
Transport: local store → `transferUserInfo`; `sendMessage` ack when
reachable, UUID dedupe; totals/usuals via `updateApplicationContext`
with revision+timestamp. Watch does NOT: BLE capture, HealthKit write,
history edit, food search, barcode, BIA, target adjustment, nagging,
supplement check-off (cut, §13). Standalone: queued events sync on
reconnect; no standalone backend path.

## 8. Improvements inventory (ranked within tiers by value/effort)

Effort S ≤1 day, M days, L week+. Must = v1; Should = planned; Could =
opt-in/vetoable. Declined items are in §13, not here.

| # | Improvement | Pain removed | Effort | Phase |
|---|---|---|---|---|
| M1 | Food-scale native live grams + tare/unit/stability | Bluefy ritual, every cooking session | M | 1 |
| M2 | Instant launch, real icon, version-stamped bundle | Shortcut→Bluefy→tabs; stale bundle hiding fixes | S | 1 |
| M3 | Scoped offline outbox (native-originated events) | Widget/watch/intent/scale logs evaporating when PC unreachable | M | 1 |
| M4 | Export/backup local state + ledger | Revoke/team-change data-loss insurance | S | 1 |
| M5 | HealthKit per-entry write + pending-ops drain | No nutrition in Health since Shortcuts declined; MCP/PWA edits converge | M | 2 |
| M6 | HealthKit read catch-up + aggregation | PC-down weigh-ins lost; manual imports | M | 2 |
| M7 | Body-scale background capture + armed honesty | PC single point of failure; away weigh-ins | M–L | 1–2 |
| M8 | Widget/Lock/control/Action Button remaining + planned→eaten | Opening app for "protein left"; planned days lying | S–M | 2 |
| M9 | Watch complication + quick-log + voice + manual weight | Phone-out-of-pocket logging/glance | M | 3 |
| S1 | Native barcode (official plugin, DataScanner) | ZXing-WASM startup cost. Demoted from Must: ZXing works | S | 2 |
| S2 | App Intents + Spotlight usuals | Siri/Shortcuts/search logging, app closed | M | 2–3 |
| S3 | Share-sheet meal photo | Camera-roll → app attach flow. Scan exists; entry point only | M | 3 |
| S4 | Waist/caliper capture UI (native entry, app-only default) | Measurement entry friction; write opt-in §5.1 | S | 2 |
| C1 | On-device label OCR pre-pass | Gemini latency/cost per label — **quantify first**: labels/week × Gemini cost/latency vs OCR build M; ship only if numbers win (checker). Label capture exists; front end only | M | 3–4 |
| C2 | SpeechAnalyzer on-device transcription | Server transcription latency; accuracy UNVERIFIED vs current; quantify utterances/day first | M | 3–4 |
| C3 | Face ID gate | Privacy polish, default off | S | 4 |
| C4 | Failure-alert notifications | Silent failures; opt-in, default off | S | 2 |

M3 scope note: Phase 14 cut full offline outbox as overreach; that stands
for web UI (online-only in v1, stated limitation: web-UI log with backend
down fails visibly, queues nothing — Nick accepts or vetoes). Native-
originated events (preset/food/weight/scale/check) queue because they
originate outside web UI. CRDT rejected: single user, append-mostly;
version-checked edits + tombstones (§9).

## 9. Backend changes (calorie_tracker; agent-implemented, additive, flagged)

Phase 1a, before Phase 1 depends on it (checker M8). No Nick schema
approval step: agent implements it in the same continuous build.
Additive only; migrations reversible, backup + rollback script tested
on a copy before production; new endpoints dormant/feature-flagged
until the native client connects, so production behavior is unchanged
until end check. PWA/MCP/existing API/scale-listener/importers/
dashboards regression suite passes before and after; results go in the
end evidence bundle. Cutover actions (Bluefy deletion, VeSync writes
off) remain Nick's at end check (§12).

1. Device auth: per-device token, **least-privilege scopes** (native event
   kinds + snapshot read; not full account write — no delete-entry/
   set-goals via device token), QR/paste-once provisioning, Keychain
   `afterFirstUnlock`, shared access group app+widget+share. Existing
   `/v1/*` Access bypass + bearer; Cloudflare service-token second factor
   vetoable, default off (rotation burden). App Attest skip (probably
   paid-only UNVERIFIED; integrity ≠ authorization). 401 pauses outbox,
   drops nothing.
2. `POST /v1/native/events`: outbox batches, event UUID idempotency,
   `applied_ops` table, per-event ack/conflict/dead-letter. Scale ingest
   extends `POST /v1/scale/reading` with source, raw grams, timestamps,
   quarantine state. Entry revision field added (HealthKit sync version).
3. HealthKit pending-ops queue + ledger (§5.2), one-writer diagnostic
   state, quarantine list/claim/discard API (claim → canonical recompute
   + write eligibility).
4. `GET /v1/native/snapshot`: today eaten+planned, targets, weekly
   budget + guide inputs, usuals (versioned), last weigh-in, quarantine
   count, server revision cursor (never client clock).
5. `health_metrics` upsert keys: (date,type) aggregates, night-start
   sleep, workout external ID (§6).
6. Shared conventions with Lift Log: outbox shape, auth UX, sync-status
   UI, App Group naming, dead-letter handling. Shared Swift package on
   second use, not speculatively.


## 10. Signing conclusion (compressed; decision deferred by Nick)

Free + WatchBridge through build and end check, staggered expiry vs Lift. $99/yr
individual = only option removing ritual + slots + revoke risk for both
apps (ad-hoc yearly; TestFlight 90-day builds are more ritual, not less).
P12: vendor registers UDIDs in their paid account, ad-hoc cert ~1 yr,
unlimited apps, no Apple ID password needed; slot resale violates Apple
license so revokes happen; revoke protection = replacement cert only,
usually new Team ID = delete+reinstall + local data loss; App Group IDs
team-bound so listed entitlements ≠ Nick's group working. AltCert
€25/yr = €15 revoke + €10 watch (verified terms Dec 29, 2026), entitlement
list unpublished. FlareStore iPhone + Apple Watch (Beta) is $13.49
per its Dec 13, 2026 terms (corrected Dec 29; a review site's $6.49 was
stale); revoke protection is contradictory in its own sources (FAQ: none
offered; store: 1-month warranty on some plans, addable) and watch
entitlements UNVERIFIED — confirm in writing what the Watch plan includes
(separate watch-app + complication profiles, HealthKit/App Group/App
Intents entitlements, exact bundle IDs, warranty length) before paying;
no refunds after device registration. P12 experiment only with vendor
answers in writing (entitlement list, group rewriting, watch profile +
test install) and only if the saving vs $99 is the point. EU
distribution irrelevant (US). Signing decision stays deferred until
Lift Log Native is proven on Nick's wrist; do not optimize the build
for one signing path, and do not buy anything.
Weekly ritual honestly: two manual reinstalls/week while free; Body
tolerates lapse better than Lift (PWA/PC fallback exists).

## 11. Build sequence, acceptance, Nick end check

Rules (Nick, 2026-12-29): agent implements the whole thing — Phases
0–3 below are agent workstreams in dependency order, NOT approval
gates. Nick checks everything at the end; no phase, decision, or
device session blocks the build. Every former gate becomes an agent
checkpoint with a pre-built fallback branch, so an end-check surprise
is a flag flip or a decision, never a rebuild: HealthKit entitlement
stripped → Phase 2 code already built behind a runtime capability
check, degrades gracefully, Nick then decides $99/P12/reduced scope;
AccessorySetupKit unproven → built behind flag, default off (§4.2);
Capacitor reuse item fails → native replacement built same pass
(§2.2); schema → additive, flagged, rollback-tested (§9). Agent
verifies everything scriptable during the build (CI, unit tests,
simulator screenshots, API contract tests, fixture replay, IPA
inspection) and delivers an evidence bundle: PASS / FAIL /
UNVERIFIED-DEVICE per criterion. Device criteria below are checked
once, at the end, in one scripted session with expected result per
step; failures = agent fix + delta re-test of failed items only,
never a full re-check. The only Nick-only items in the whole project
sit at the end and block nothing before them: Apple ID sign-in/trust/
Developer Mode at install, any $99/P12 purchase, and cutover actions
(Bluefy deletion, VeSync writes off, §12). Until the end check
passes, PWA/Bluefy/PC listener carry production and native is an
inert addition.
Nick-time total ~2–3 hours, all at the end: one main install/check
session ~90–120 min (setup, auth sheets, both scales, ≥10 background
trials across states, Health app check, one-writer confirm,
widget/watch logs, 10-package barcode, quarantine test with a second
person or weights), plus passive follow-ups that block nothing (3
armed mornings, one real cooking session, day-8 renewal check).
Token provisioning, Action Button assignment, and label photos for
the OCR bake-off are inside those numbers, not extra surprises. Nick
may veto any §14 default async at any time; a veto is an agent rework
item, not a stop.

### 11.1 Lessons from Lift Log Native build (2026-12-29; apply, don't relearn)

Lift Log Native (`lift_log_native`, built same day) is the reference
implementation for process. Copy its working patterns; its surprises
are already paid for:

- **CI shape:** split jobs from day one — fast Linux/web tests, shared-
  logic unit tests, and separate Mac jobs (IPA build, phone simulator,
  watch simulator). GitHub Mac runners queue hard: Lift's three Mac jobs
  sat queued 15+ min and were once cancelled by GitHub for no free Mac,
  and Xcode-27 runners were the bottleneck while macOS-26 runners were
  freer. Pin current action versions, target the freer runner image,
  and treat "queued/cancelled for capacity" as rerun, not failure.
  Web/shared tests must pass without any Mac so progress is provable
  while Mac jobs wait.
- **Test the shared logic first, device-free:** Lift's timer/logging
  rules reached 33/33 and web sync 22/22 (incl. duplicate-delivery
  idempotency and not overwriting a PWA save) before any native code
  compiled. Same here: outbox, dedupe, aggregation, and scale-frame
  decoding get exhaustive unit/fixture tests; native layers stay thin.
- **Branch + merge rule:** work on a branch (Lift used `ci-split`),
  merge to master only when CI is green + criteria table filled;
  master is not production, so no Nick approval gate on merge. Keep
  `AGENTS.md` current ("Where work picks up next": status, vetoable
  decisions, known limits, log-reading commands) so any session can be
  cleared and resumed from a short paste; commit/push before handoff.
- **IPA inspection is evidence:** verify bundle contents programmatically
  (phone app, widget, Watch app, exact bundle IDs, architectures —
  watchOS 27 = arm64-only is correct for Series 9/Ultra 2/SE 3+).
  Simulator screenshots of key states are part of the bundle, labeled
  simulator, never device proof.
- **WatchBridge reality:** automatic renewal SKIPS apps containing a
  Watch app — free signing = manual reinstall of phone+watch every
  7 days (Wi-Fi OK after USB pairing). Stock SideStore/AltStore do not
  sign/install watch companions. Nick's laptop-to-iPhone USB data
  connection is currently blocked (charging only; 3 cables, Apple
  Devices + iTunes blind, Device Manager silent, Wired Accessories =
  auto-allow-when-unlocked) — device checks stay UNVERIFIED until that
  resolves; never block the build on it, and never claim device proof
  from simulator/CI.
- **Fake-Watch fallback pattern:** Lift added a phone-only build variant
  (same bundle ID/code, build flag, no Watch target in IPA) for
  SideStore auto-refresh, plus Live Activity Smart Stack layout,
  interactive App Intent buttons, notification actions, and Shortcuts
  intents. Mirror the pattern where it fits (widget/intent logging
  without the Watch app). Known limits found: Smart Stack fits only
  4 buttons (swap the 4th by state), button support on watchOS 27
  Smart Stack unconfirmed, a silent notification does not vibrate
  (silent sound file gets phone vibrate; Watch may still chime outside
  Silent Mode), and SideStore "Refresh All Apps" automation reportedly
  fails silently on some versions and is unconfirmed alongside
  Tailscale — manual refresh first, automation only after a witnessed
  success.
- **Same bundle ID across variants** so switching native / phone-only
  preserves local settings/data; verify in IPA reports.
- **Deviations are reported, not hidden:** when platform limits force a
  change from spec (button count, notification behavior), log it in
  AGENTS.md + evidence bundle with the reason, keep building.

- **Added 2026-12-29 (later the same day), from Lift's Mac jobs:** a timeout is
  not missing capacity: classify by log and conclusion, never requeue a
  timeout by itself. Every simulator command has its own time limit and is
  printed before it runs. Every job uploads its results with
  `if: always()`. Step limits come from measured times with headroom;
  slow suites are split, share no state, and wait for conditions. Hold
  pushes while Mac jobs are queued or running. Regression-test state
  leaking across days, entries and sessions. Nick's USB-A→C cables are
  charge-only; C→C cables work, but the laptop has no USB-C port.

### Phase 0 — Proof slice (real project, final IDs, retained code; agent workstream)
Plain Swift shell (Capacitor Phase 1). HealthKit auth/write/read/replace/
delete + background-delivery wake; correlation test; ESF-551 adv capture
+ GATT dump + frame corpus + foreground/background capture matrix +
late-subscribe + contention; **AccessorySetupKit behind flag**; ESN00 live
grams; widget/App Group round-trip; control + intent-to-outbox (minimal
outbox stub Phase 0, full M3 Phase 1); watch install + event +
complication; Capacitor reuse-audit checklist drafted with spike results;
signing accounting with Lift installed.
- A1 CI unsigned IPA from clean checkout, pinned versions, README.
- A2 WatchBridge install phone+watch; slots/App IDs recorded.
- A3 Profile inspected: HealthKit/background-delivery/App Group present
  or stripping documented; granted group ID recorded; widget reads
  app snapshot. If stripped: already-built Phase 2 degrades
  gracefully; Nick decides $99/P12/reduced scope at end check (§12).
- A4 HealthKit round-trip; Health app shows samples, correct source;
  correlation verdict recorded.
- A5 Background delivery wake (suspended) ≤15 min latency recorded;
  force-quit behavior recorded. Threshold: wake occurs, not instant.
- A6 ESF-551 foreground capture end-to-end.
- A7 Background capture: **≥9/10** backgrounded+suspended trials land
  without app open; system-terminated reported separately (target ≥8/10,
  not gate); force-quit/ASK outcome recorded per §4.2 flag.
- A8 ESN00 live grams, tare/negative/unit/stability behave.
- A9 Watch event → phone; complication shows pushed totals.
- A10 UNVERIFIED register updated with evidence per item.

### Phase 1a — Backend (§9) + Phase 1 — Phone daily driver
Capacitor wrap per audit, device auth, outbox, ESN00 in Add/Quantity/
Entry, ESF-551 capture + armed card + quarantine, export/backup, haptics.
- B1 Real food log native → backend/PWA/MCP; audit checklist all checked.
- B2 Full cooking session native food-scale; Bluefy unopened.
- B3 Three consecutive armed mornings captured without app open (any
  source, deduped one row, source badge correct).
- B4 Quarantine: in-band/out-of-Nick-band reading quarantined, excluded
  canonical/HealthKit, claim/discard/auto-expire verified (expiry via
  clock-shift test data, not 7-day wait).
- B5 Native-originated offline log queues + syncs, no duplicate on
  retry; web-UI offline failure visible, nothing silently queued.
- B6 PWA/MCP/PC-listener regression pass.
- B7 Cold launch to interactive Today ≤2 s median of 5 (device, recorded);
  Bluefy ritual timed once for comparison, not a gate.

### Phase 2 — HealthKit two-way + glance
Write ledger + pending-ops drain, read aggregation, one-writer diagnostic,
widget/control/Action Button, barcode, waist/caliper entry.
- C1 Health totals = Body Tracker eaten totals ±1 kcal / ±0.5 g per macro
  for a full day, flagged partials excluded and listed.
- C2 Edit/delete via MCP with phone app closed → open app → Health
  converges (replace/delete, no duplicates); planned writes nothing;
  backdated/planned→eaten timestamps per §5.1.
- C3 VeSync catch-up: capture unavailable both paths → VeSync opened →
  import deduped, origin marked, canonical correct.
- C4 Steps/sleep/RHR/workouts match Health app daily values (steps ±1%,
  sleep interval ±5 min); targets unchanged by activity.
- C5 One-writer diagnostic three-state behavior verified incl.
  cannot-see; VeSync off-checklist (nutrition/BIA/weight date) recorded.
- C6 Widget/control remaining matches app incl. planned; preset +
  planned→eaten from widget land once, Undo on phone.
- C7 Barcode ≥9/10 real packages first-pass ≤3 s, UPC-A normalization,
  duplicate suppression.
- C8 BIA audit: no body-fat display/write/read in code or samples.

### Phase 3 — Watch + intents/share
- D1 Watch usual log → backend/PWA; totals/complication update; stale
  usuals labeled.
- D2 Watch voice resolves exact IDs; new-food approval on phone.
- D3 Intent/Action Button log app-closed via outbox; duplicate deduped.
- D4 Share photo → queue → meal-scan review; share sheet unblocked.
- D5 OCR/Speech bake-off only if §8 quantification justifies: ship OCR
  only if ≥95% field exact-match **and** faster/cheaper than Gemini path
  on Nick's labels; else recorded no-ship.
- D6 Renewal: weekly reinstall preserves data/auth/widget/armed state;
  lapse recovery documented. (Time-based; silence ≠ pass — agent checks
  day 8, one line, per Lift rule.)

Phase 4 only on Nick pull: Face ID, failure notifications, combined/
SwiftUI revisits, signing migration. Nothing starts on agent inference.

## 12. Risks, rollback, cutover

WatchBridge strips entitlements (discovered at end check) → HealthKit
features degrade gracefully in the already-built app; Nick then
decides $99/P12/reduced scope. Everything else (Bluefy death, scales,
watch, widgets) already works either way. Background BLE <80% armed
mornings/14 days → labeled best-effort, PC primary, no pretense.
Force-quit habit → armed honesty + ASK flag flip at end check.
Double-count → §5.4 one-writer diagnostic at end check, before
VeSync writes go off.
Net-carb/BIA corruption → C1/C8 audits. Expiry lapse → PWA/PC/MCP carry;
outbox/ledger survive install-over. Capacitor treadmill ×2 apps → match
Lift major, small plugins, merge trigger includes this cost. Backend
down → outbox + honest stale UI. Cost: no new recurring services; public
repo CI; Gemini unchanged (OCR only if numbers win); signing $0 default.
**Cutover** (Bluefy shortcut deleted, VeSync writes off): 14 consecutive
days morning capture any-source deduped, native-only food-scale sessions,
C1 totals matching, one renewal survived. Until then old paths warm.
Rollback always = today's PWA/Bluefy/PC listener.

## 13. Out of scope (declined, not re-pitched)

Micronutrient tracking (sugar/sodium write default off, §5.1), progress
photos, fasting/eating-window help incl. Live Activity countdown and
Smart Stack eating-window relevance, grocery, recipe import, second
profile (quarantine auto-expires, §4.4), other biometrics incl. HRV/
respiratory/SpO2/temp/medications-read/supplement check-off, lazy icon
backfill, demo mode. Label/whole-meal scanning exist (S3/C1 entry/front
end only). Also: App Store, other users, Android, PWA/MCP replacement,
standalone watch, activity-adjusted targets, readiness scores, BIA.

## 14. Decisions (all 17 approved by Nick 2026-12-29; agent builds as written)

1. Separate app v1 (§2.1 trigger). 2. Capacitor + custom Swift (§2.2).
3. Free signing through build + end check, staggered expiry. 4. Waist HealthKit
write OFF. 5. Sugar/sodium write OFF. 6. No historical backfill.
7. PC listener kept. 8. Canonical lowest-of-day + guards (§4.4).
9. Quarantine ±7 lb, 7-day auto-expire, no notification. 10. Daily guide
formula §7.1 (clamp weekly÷days, 2,400–2,800). 11. 00:00–04:59 snack
date default yesterday. 12. Notifications/Face ID off. 13. Action Button
= voice. 14. Health uploads MCP-readable per-type (§6). 15. Web-UI
offline = visible failure, no queue (M3 scope). 16. Repo
`body_tracker_native` public, fixture redaction. 17. Bearer-only device
auth, least-privilege scopes.
All 17 approved by Nick 2026-12-29. Agent builds them as written in
one continuous implementation. No mid-build check-ins, approvals, or
device sessions; Nick checks everything at the end.

## Appendix A — Claim-mapped sources (checked 2026-12-29)

- Free capabilities/HealthKit: Apple tables https://developer.apple.com/help/account/reference/supported-capabilities-ios (checkmarks not text-extractable) + transcriptions https://expo.dev/blog/apple-developer-program-explained-free-vs-paid , https://borel.one/guides/free-apple-id-vs-developer-program ; device reports https://zenn.dev/yumeneco/articles/healthkit-free-apple-id?locale=en , https://github.com/shawpac/foodjournal/blob/HEAD/CLAUDE.md ; contrary https://github.com/owen282000/life-dashboard-companion-app-ios/blob/HEAD/docs/usage.md ; limits https://developer.apple.com/support/compare-memberships/
- HealthKit mechanics: https://developer.apple.com/documentation/xcode/configuring-healthkit-access · /healthkit/executing-observer-queries · /healthkit/hkanchoredobjectquery · /healthkit/authorizing-access-to-health-data · correlation guidance https://developer.apple.com/documentation/healthkit/about-the-healthkit-framework · sync IDs https://nonstrict.eu/wwdcindex/wwdc2017/221/
- BLE: https://github.com/ronnnnnnnnnnnnn/etekcity_esf551_ble · https://blescalesync.dev/guide/supported-scales · TN3115 https://developer.apple.com/documentation/technotes/tn3115-bluetooth-state-restoration-app-relaunch-rules · https://punchthrough.com/ios-ble-scanning-guide/ · watch budget https://nonstrict.eu/wwdcindex/wwdc2022/10135/
- Surfaces: WidgetKit/controls/intents/Live Activities/WatchConnectivity/Vision/Speech Apple docs (developer.apple.com/documentation/{widgetkit,appintents,activitykit,watchconnectivity,visionkit,vision}) · SpeechAnalyzer https://developer.apple.com/videos/play/wwdc2025/277/ · RecognizeDocuments https://developer.apple.com/videos/play/wwdc2025/272/
- Architecture: https://capacitorjs.com/docs/main/reference/support-policy · https://capacitorjs.com/docs/apis/health-fitness · https://github.com/ionic-team/capacitor-barcode-scanner · https://github.com/Cap-go/capacitor-health · https://github.com/capacitor-community/bluetooth-le · Cloudflare https://developers.cloudflare.com/cloudflare-one/access-controls/service-credentials/service-tokens/
- Signing: https://www.altcert.dev/terms · https://flarestore.vip/tos/ + https://flarestore.app/faq/ (conflicting watch claims) · https://cert.fish/guide/troubleshooting/new-certificate · https://developer.apple.com/programs/enroll/
- Ground truth: lift-log-native-spec.md, health-training-nutrition.md, custom.body-tracker CONNECTOR.md, calorie_tracker SPEC excerpts.

## Appendix B — UNVERIFIED register (agent evidence during build; device items settle at end check)

WatchBridge entitlement/group/bundle preservation; slot accounting with
Lift; ESF-551 adv service UUID/interval/wake, GATT UUIDs, frame offsets,
late-subscribe yield, receipt lag; capture rate by app state; ASK picker
+ relaunch + free-signing; HealthKit background latency, correlation
behavior, write-only auth, limited-history sheet; auth/delete ownership
across reinstall/renewal; free→paid Team ID; control/share on free;
barcode/OCR/speech accuracy; widget budget/complication interactivity/
intent budget/WC payload (guidance numbers); P12 watch/entitlements;
Capacitor major Lift proves on; web bundle audit items; armed battery;
cold-launch time.

## Appendix C — Checker round (2026-12-29): findings → resolution

Fresh checker agent, adversarial mandate. Material findings and fixes:
1. Declined re-pitches (eating-window Live Activity, supplement/meds,
   waist-write default on, sugar/sodium, HRV) → cut or default-off (§5.1,
   §6, §7, §13). 2. Cumulative double-count → statistics-collection
   aggregation + Health-app comparison criteria (§6, C4). 3. Non-native
   edits stale HealthKit → server pending-ops queue + revision + MCP
   edit/delete criterion (§5.2, C2); sample timestamps specified.
4. Weekly-guide/planned/slot semantics undefined → §7.1 definitions.
5. Capacitor reuse unaudited + multi-process model missing → audit gate
   + process/store/token model (§2.2). 6. Plugin census missed official
   plugins; TN3115/ASK mischaracterized → census completed, ASK is
   decision gate (§2.2, §4.2). 7. Quarantine privacy/lockout + minimum
   statistic bias → auto-expire, cluster prompt, erroneous-low guard,
   readings/day (§4.4). 8. Phase dependencies + Nick-time 4× understated
   → Phase 1a, honest 2–3 h (§11). 9. Non-binary criteria → thresholds
   A5/A7/B3/B7/C1/C7/D5. 10. Armed-state false confidence + ESN00 gaps →
   inferred labeling, tare/unit/stability (§4.3, §4.5). 11. Merge/App-ID
   costs understated → honest migration cost, weekly ID churn (§2.1,
   §2.3). 12. One-writer false-negative + VeSync BIA → three-state check,
   BIA-off checklist (§5.4). 13. Deleted-in-Health/anchor loss → §5.2.
14. Security: least-privilege scopes, MCP exposure, fixture redaction
   (§6, §9 item 1, §2.3). 15. False claims corrected: TN3115 relaunch,
   FlareStore watch pricing, correlation guidance, App ID framing.
16. Padding cut: §1/§10 compressed, Could tier pruned, cross-refs fixed,
   sources claim-mapped. Draft 1,157 lines → this revision.
Kept per checker: BIA exclusion, net-as-total, per-entry + sync IDs,
pending-connect, PC redundancy, foreground reconciliation, separate-app
rationale tied to deferred signing.
