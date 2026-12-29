# AGENTS.md

Native iPhone and Apple Watch companion for Body Tracker, a self-hosted calorie and weight tracker
(`calorie_tracker`). For one user. Read `SPEC.md` first: it is the contract, all 17 decisions in §14 are approved.

## Status (as of 2026-12-29, 13:00 Chicago)

**The user's instruction for this build:** Phases 0 to 3 in one go, no sign-off per phase, no check-ins, no device
sessions. The user checks everything at the end (`docs/end-check.md`). This overrides the usual stop at each phase.

- **Written, not yet compiled:** everything under `ios/` (app, widget and controls, share sheet, Watch app and
  complications, unit and UI tests), `project.yml`, `scripts/{package,inspect-ipa,run}.mjs`,
  `scripts/{watch-shots,pair-test}.sh`. No Mac has seen any of it. Expect compile errors.
- **Green on Linux at a7cbbb3:** `core` (all Core tests), `contract` (8 of 8, including pg_dump backup, rollback and
  restore), `web` (10 of 10 bridge tests).
- **Server part:** `calorie_tracker`, branch `native-backend`, pushed at 944fccb (the commit in
  `web/UPSTREAM_COMMIT`). 512 of 512 tests, typecheck and build passed on the laptop. NOT merged, NOT deployed, off unless
  `NATIVE_ENABLED=true`. It stays that way until the end check. Leave its branch `today-add-speed` alone.
- **Nothing is proven on a device.** `master` here has only the setup commit.

## Where work picks up next

**GitHub state when this was written:**

| Run | Branch, commit | State |
| --- | --- | --- |
| 52589736319 (iOS) | `ci-build` be3dc9b | `web` passed. `watch-simulator` FAILED at "Build both apps" (real compile errors, below). `ipa` and `phone-simulator` queued for a Mac |
| 52589735694 (Tests) | `ci-build` be3dc9b | `core` FAILED: two mutating calls inside `#expect` in StaleStateTests, fixed in a7cbbb3. `server` running |
| 52590103580 (Tests) | `linux-only` a7cbbb3 | `core`, `contract`, `web` passed. `server` running |

`ci-build` is **ahead of GitHub on purpose**: a7cbbb3 and the commit with this text are local only. A push to `ci-build`
starts a new Mac run at the back of the queue.

**Known failure, not fixed yet:** `ios/Glance/DemoData.swift` (lines 11 to 28) does not compile: "missing argument for
parameter 'from'". Its `Snapshot` types are built with memberwise initializers, which are internal to the `BodyCore`
package. Give them public initializers in `Core/Sources/BodyCore/Snapshot.swift`, or decode the demo data from JSON. The
file is DEBUG only, so `phone-simulator` will fail the same way, while `ipa` (Release) may get further. The build stopped at
the first target with errors, so more will follow. The later steps of that job then failed only because there was no app
to install; let them run only if the build passed. **Second known failure:** `scripts/pair-test.sh`
cannot pair iPhone 17 Pro with Series 11: one of them already has its maximum of pairs. The runner's image comes with pairs
(`simctl list pairs`, in the log of job 162728041297): use one of those instead of making one.

1. Read run 52589736319: `node scripts/ci-why.mjs 52589736319`, then
   `gh run view 52589736319 --log-failed` and `gh run download 52589736319 -D build/ci`. A job that never got a machine is run
   again; a timeout is read, never requeued.
2. Look at the `server` job (calorie_tracker's own suite, one process, limit 15 minutes). It had run about 10 minutes, while
   the same suite takes about 30 seconds on the laptop in four parts with a database each. It has never finished in CI: find
   out whether it hangs or is only slow, and split it if so.
3. Fix all compile errors from all three Mac jobs in one batch. A read-through of `ios/` by a second reader was started and
   stopped before it reported, so there are no findings from it; worth doing before the next push. Then push `ci-build` once.
   Linux tests alone can be tried without touching the Mac queue: `git push origin HEAD:linux-only` (delete that branch at
   the end).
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
| 2 Own time limit per simulator command, logged; uploads `if: always()` | New: `scripts/run.mjs`; pairs and boot status are printed; every job uploads, also `ipa`. Watch screenshots are uploaded before the paired step that can hang. Some plain `simctl list` calls inside `$(…)` have no limit yet |
| 3 Headroom, split suites, no shared state, no fixed sleeps | Unit and UI tests are separate steps, each test starts reset, waits are on conditions. A few short sleeps remain for drawing. Limits are guesses until measured |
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
- calorie_tracker's own tests need a Postgres in `TEST_DATABASE_URL`; `scripts/postgres.mjs` starts a throwaway one.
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
