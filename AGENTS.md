# AGENTS.md

Native iPhone and Apple Watch companion for Body Tracker, a self-hosted calorie and weight tracker
(`calorie_tracker`). For one user. Read `SPEC.md` first: it is the contract, all 17 decisions in §14 are approved.

## Status (as of 2026-12-29, 13:45 Chicago)

**The user's instruction for this build:** Phases 0 to 3 in one go, no sign-off per phase, no check-ins, no device
sessions. The user checks everything at the end (`docs/end-check.md`). This overrides the usual stop at each phase.

- **Not proven to compile:** everything under `ios/`. A Mac has only got as far as `ios/Glance/DemoData.swift` (be3dc9b).
  That error, and everything a full read-through found, is fixed in the commit with this text. More errors are likely.
- **Tests:** `core` and `contract` (8 of 8) passed on Linux at a7cbbb3; Core has since gained public initializers that no
  compiler has seen. On the laptop with this commit: bridge 10 of 10, contract 7 of 7 (backup and rollback needs Docker, CI only).
- **Server part:** `calorie_tracker`, branch `native-backend`, pushed at 944fccb (the commit in
  `web/UPSTREAM_COMMIT`). 512 of 512 tests on the laptop (`scripts/server-tests.mjs`). NOT merged, NOT deployed, off unless
  `NATIVE_ENABLED=true`. It stays that way until the end check. Leave its branch `today-add-speed` alone.
- **Nothing is proven on a device.** `master` here has only the setup commit.

## Where work picks up next

The runs to read are those of f0e09e4: Tests 52599063252 (failed in `server`, fixed, see below) and iOS 52599063433 (`ipa`
passed; both simulator jobs still waited for a Mac on 2026-12-29). Do not push before that iOS run has completed: put any fix
it needs with the `server` fix and push once. The user or their assistant watches GitHub and says when it is done: start no watcher.

What the last runs showed, and what was changed:

- Tests run 52599063252, `server` 488 of 512: the suite took its environment from the machine. CI has no `SESSION_SECRET` (three
  database suites could not start) and is on UTC (three tests expect Chicago). `scripts/server-env.mjs` now gives the suite a
  fixed environment and nothing else of the machine; test: `tests/server-env.test.mjs`. Reproduced on the laptop with `TZ=UTC`
  and no secret, then 512 of 512 the same way. Not yet seen on GitHub.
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
3. Watch for: does `app.open(URL)` in the UI tests start the app again (it would reset it through `BT_RESET`)?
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
