# AGENTS.md

Native iPhone and Apple Watch companion for Body Tracker, a self-hosted calorie and weight tracker
(`calorie_tracker`). For one user. Read `SPEC.md` first: it is the contract, all 17 decisions in §14 are approved.

## Status (as of 2026-12-29, evening Chicago)

**The user's instruction for this build:** Phases 0 to 3 in one go, no sign-off per phase, no check-ins, no device
sessions. The user checks everything at the end (`docs/end-check.md`). This overrides the usual stop at each phase.

- **Compiles:** all of `ios/` at f0e09e4 on a Mac (iOS run 52599063433). The Swift changed after that has only been checked for
  syntax on the laptop. Tests of the screens and the paired-simulator test have not passed yet.
- **Tests:** at f0e09e4 `core`, `web` and `contract` passed on Linux. On the laptop with this commit: `npm test` passes, contract
  passes (backup and rollback needs Docker, CI only), server 512 of 512 with `TZ=UTC` and no secret.
- **Server part:** `calorie_tracker`, branch `native-backend`, pushed at 944fccb (the commit in
  `web/UPSTREAM_COMMIT`). Its tests: `scripts/server-tests.mjs`. NOT merged, NOT deployed, off unless
  `NATIVE_ENABLED=true`. It stays that way until the end check. Leave its branch `today-add-speed` alone.
- **Nothing is proven on a device.** `master` here has only the setup commit.

## Where work picks up next

`ci-build` and `mc/issue-1` were pushed together, once, with the commit that holds this text (GitHub issue 1). Its two runs, iOS and
Tests, are the ones to read. The user or their assistant watches GitHub and says when they are done: start no watcher. No pull
request to `master` before CI is green and the criteria are filled in. No Mac has compiled or run this commit's Swift yet.

What the runs of f0e09e4 showed, and what this commit changed:

- Tests run 52599063252, `server` 488 of 512: the suite took its environment from the machine. CI has no `SESSION_SECRET` (three
  database suites could not start) and is on UTC (three tests expect Chicago). `scripts/server-env.mjs` now gives the suite a
  fixed environment and nothing else of the machine; test: `tests/server-env.test.mjs`.
- Tests run 52633269376 (`85f2dfc`) was green but counted 478 server tests of 512 (twin 476): `--test-force-exit` drops buffered
  results in the pipe and exits 0. Removed `--test-force-exit` from `scripts/server-tests.mjs`; per-test and per-part timeouts
  still guard hangs.
- Issue #3 (2026-12-29, Linux-only A1 + A1b): added cross-platform static IPA inspector `scripts/inspect-ipa-linux.py` (stdlib
  Python 3, parses binary/XML plists and Mach-O `LC_CODE_SIGNATURE` entitlements without macOS tools), regression suite
  `tests/inspect-ipa-linux.test.mjs`, and Linux `ubuntu-latest` fast-lane workflow `.github/workflows/ipa-inspect.yml` (downloads
  the latest unexpired `ipa` artifact and fails on any named assertion failure; leaves `.github/workflows/ios.yml` untouched).
- Issue #5 (2026-12-30, existing-backend fallback login on `mc/issue-5` targeting `ci-build`): added bearer API token fallback connect
  path alongside the unchanged pairing-link flow (`PairView.swift`, `Vault.Key.apiToken`, `Server.connectFallback`, `FallbackAPI.swift`
  in `BodyCore`, native `FallbackHomeView.swift`, `Hub.syncFallback`, and `WatchLink` fallback session sync) using only existing
  production `/v1/tools/*` (+ `/v1/health/export` weekly fallback when `agentHistory` is off; `/v1/voice/log` for Watch dictation),
  with idempotent `log_meal` (`idempotencyKey`) + `flock` drain locking, slot-UUID preservation, `.confirmSlot` via `move_entry`,
  Watch `canUndo: false` / hidden repeat-meal, honest unavailable/cached goals (no invented defaults), Core tests (`FallbackTests.swift`),
  iOS unit tests (`BodyTrackerTests.swift`), real-server contract tests (`backend.test.mjs`), and PR IPA build + Linux inspection +
  PR/issue artifact reporting workflow (`.github/workflows/ipa-pr.yml`). Local: `npm test` 18/18, `web:build` pass,
  `test:contract` 9/9 local (1 Docker-only skipped), `server-tests` 512/512. Mac IPA + Swift/iOS tests verified in CI.
- iOS run 52599063433: everything compiled on a Mac, `ipa`, the tests inside the app and the Watch screenshots passed.
- `phone-simulator`, five tests of the screens. The app itself worked: Today was on the screen with its foods.
  - A food on Today is one web **button** ("Test oats Test oats 80 g 304 kcal"), not a text. The tests look for that now.
  - `XCUIApplication.open(URL)` does start the app again, with the environment of the last start: `BT_RESET` unpaired it. The
    helper `open(_:)` clears the environment first, so these tests now also cover a cold start from a link.
  - A failure does not end an `async` test: its body went on during tearDown and hung for 4 minutes. A missing screen throws now.
  - Health: the list of iOS did not come within 20 seconds, in the first test on a fresh simulator. Slow start or lost tap is
    **not known**; the test waits up to 2 minutes and taps again. What follows it in that test has never run. Read ahead, it
    would have failed on rows below the edge of the screen; it scrolls them up now.
- `watch-simulator`, paired step: the phone's numbers reached the Watch, the Watch's taps never reached the phone ("Waiting for
  iPhone"). A failed `sendMessage` was only followed by `transferUserInfo`, which Apple does not support in the simulator, and
  nothing tried again until the next tap or opening. `PhoneLink` now repeats every 10 seconds while the app runs and something
  is unsent. **Why** the messages failed is not known (nothing was logged): the script now waits until the phone is reachable,
  and on a failure prints both apps' logs with the error code.

Earlier runs:

- iOS run 52589736319: `DemoData.swift` used initializers that are internal to `BodyCore`; they are public now. `ipa` and
  `phone-simulator` never got a Mac, so nothing is known about them.
- `simctl pair` said no (error 403): the Mac's Watches come paired. `pair-test.sh` now takes the newest existing pair with the
  Watch it is given. The phone in it is an iPhone 17 Pro Max.
- The later steps of a simulator job run only if its build passed. The phone job picks one simulator by ID, because the Mac has
  two named "iPhone 17".
- Tests run 52590103580, `server` over 15 minutes: a **hang**, not slowness. CI never ran the migrations, so the first
  `before()` failed, its database connection stayed open and the process never ended. `scripts/server-tests.mjs` migrates one
  database per part, runs four parts at once (under a minute on the laptop) and has limits per test and per part.

1. Read the new runs: `node scripts/ci-why.mjs <run>`, `gh run view <run> --log-failed`, `gh run download <run> -D build/ci`.
   A job that never got a machine is run again; a timeout is read, never requeued.
2. Fix all compile errors from all three Mac jobs in one batch, then push `ci-build` once. Linux tests alone can be tried
   without touching the Mac queue: `git push origin HEAD:linux-only` (delete that branch at the end).
3. If the paired step fails again, start with "== watch log" in `pair.log`: the WatchConnectivity error code is there.
4. When green: read `ipa-report.txt`, look at every screenshot (label them simulator), set step time limits from the measured
   times with headroom.
5. Write `docs/evidence.md`: PASS, FAIL or UNVERIFIED-DEVICE for each of A1–A10, B1–B7, C1–C8, D1–D6, the updated register
   of SPEC Appendix B, the deviations below, and D5 as no-ship (OCR and speech, no numbers that justify them). Add the
   simulator results to `docs/capacitor-audit.md`, and check every label in `docs/end-check.md` against the screenshots.
6. Merge `ci-build` into `master` without asking, once CI is green and the criteria are filled in. Report the build sha.
7. Closing report to the user, including the answer they are still owed about the six lessons from Lift Log's CI (next
   section), and that SPEC.md was redacted for the public repo (a household member's name and the private hostname).

### Owed to the user: the six CI lessons

They asked which were already satisfied, which were changed, and what the lessons would have caught.

| Lesson | State |
| --- | --- |
| 1 Timeout is not capacity | New: `scripts/ci-why.mjs` tells them apart by log, conclusion and whether a machine was assigned. Nothing requeues by itself |
| 2 Own time limit per simulator command, logged; uploads `if: always()` | New: `scripts/run.mjs`; pairs and boot status are printed; every job uploads, also `ipa`. Watch screenshots are uploaded before the paired step that can hang. The `simctl list` calls inside `$(…)` have one too |
| 3 Headroom, split suites, no shared state, no fixed sleeps | Would have caught the hanging `server` job; it now runs in four parts with a database each. Unit and UI tests are separate steps, each test starts reset, waits are on conditions. A few short sleeps remain for drawing. Limits are guesses until measured |
| 4 Hold pushes | Followed. `ios.yml` never cancels a running job (`cancel-in-progress: false`), but a new push does replace one that waits |
| 5 Stale state | Would have caught, all in uncompiled drafts and now fixed: "Undo last" reaching back days (now 2 hours), the widget's Repeat logging another meal than it shows, a voice sheet left open logging to yesterday, the Watch showing yesterday's meals. The scale's rule that the same weight next morning counts moved into Core. Tests: `StaleStateTests.swift`, `testAnOldWidgetDoesNotRepeatAnotherMeal` |
| 6 USB cables | A→C cables are charge-only, C→C work, the laptop has no USB-C port. In `docs/end-check.md`; blocks nothing |

## Layout

See `README.md`. Targets and their source folders are in `project.yml`. `docs/end-check.md` is the user's script,
`docs/capacitor-audit.md` the check of the web screens inside the app.

## Rules (do not regress)

- BIA (body fat, lean mass, BMI, impedance) nowhere: no display, read or write. The IPA check looks for it.
- Health writes: per entry with sync IDs, from switch-on forward, carbs = net + fiber. Waist, sugar, sodium off.
- Activity never changes eating targets. Armed state is labeled as a guess where it is one.
- The page never sees a token. Each phone has two: `btd_` (native routes) and `btu_` (bundled screens, route allowlist).
- No service worker in the app. Web saves that fail are shown, not queued; only native logs queue.
- The App Group is looked up at run time (signing tools rename it). Same bundle ID in every IPA variant.
- `BTAccessorySetupEnabled` is off, except in `BodyTracker-ask.ipa`. The plist keys come with it: the app crashes without them.
- Declined list: SPEC §13. Face ID, failure notifications and the rest of Phase 4 only when the user asks.

## Working rules

- Public repo: no names, addresses, private hostnames ("the custom domain"), tokens or real food and weight data. Fixtures are
  invented. Do not use the live Body Tracker connector's data.
- Push rarely while Mac jobs wait or run. Simulator results are never device proof.
- Never edit `lift_log_native` from here; it is only the example.

## Environment

- Laptop: Windows, Node 26, no Mac, Swift, Docker or WSL. Swift is compiled only in CI: `macos-26`, Xcode 26.6, deployment
  target iOS and watchOS 26.0.
- `CALORIE_TRACKER_DIR=C:/dev/calorie_tracker npm run test:contract` uses the local checkout. Its test server has controls on
  port+1: `/pair /entries /weights /log /edit /remove /down /up /status`.
- calorie_tracker's own suite: `CALORIE_TRACKER_DIR=C:/dev/calorie_tracker node scripts/server-tests.mjs` (throwaway Postgres).
- The live server runs on another PC, not on this laptop.

## Deviations and findings to report

- Built for iOS 26 with Xcode 26.6, not 27: those Macs are free more often. The Watch app may therefore contain arm64_32 too.
- WatchBridge 0.1.10 (read in its source) registers App Groups but not HealthKit, so Apple Health probably needs the $99
  program. The app checks its signature at run time and hides Health if it is missing (A3).
- Apple's VisionKit scanner instead of `@capacitor/barcode-scanner`; one Capacitor plugin instead of four; pairing by link, no QR.
- Entries from the app have origin `web` on the server: a new enum value could not be rolled back.
- Health reads go back 14 days at first run. The server allows undo for 48 hours; "Undo last" offers only the last 2.

## Decided: do not raise again

The declined list in SPEC §13 (2026-12-29).

## History

- 2026-12-29: server branch, Core, bridge, contract tests and first draft of all apps in one session.
