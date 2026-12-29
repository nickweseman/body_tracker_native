# Body Tracker Native

iPhone and Apple Watch companion for a self-hosted calorie and weight tracker
([calorie_tracker](https://github.com/nickweseman/calorie_tracker)). For one user. It reads the kitchen and body
scales over Bluetooth, syncs with Apple Health, and logs from widgets, the Action Button, Siri and the Watch. The web
app stays the main thing and is unchanged; its screens are bundled here.

## How it is put together

| Part | Where |
| --- | --- |
| Rules shared by phone, widget and Watch: outbox, scale protocols, Health plan, what is left today | `Core` (Swift package, tested on Linux) |
| iPhone app: web screens in Capacitor, native screens, scales, Health | `ios/App` |
| Widget and controls, share sheet, Watch app, complications | `ios/Widgets`, `ios/Share`, `ios/Watch`, `ios/WatchWidgets` |
| Bridge between the web screens and native code | `web/bridge.js` |
| Which version of the web app and server this belongs to | `web/UPSTREAM_COMMIT` |
| Xcode project definition (XcodeGen) | `project.yml` |

## Build

Everything builds on GitHub Actions; no Mac is needed. `tests.yml` runs on Linux at every push. `ios.yml` runs on Mac
runners for `master` and `ci-*` branches, or by hand (Actions → iOS → Run workflow). Its **ipa** artifact holds the
apps and `ipa-report.txt`.

If a run was cancelled, `node scripts/ci-why.mjs` says whether no Mac was free (run it again) or something hung (don't).

On a Mac with Xcode 26.6 and Node 24: `npm ci && npm run web:build && xcodegen && open BodyTracker.xcodeproj`.

On any computer with Node 24:

- `npm test`: the bridge
- `npm run test:contract`: against the real server code, on a throwaway database
- `node scripts/server-tests.mjs`: the server's own suite at the pinned commit
- `npm run preview`: the web screens in a browser with a stand-in for the native parts

## Install

`docs/end-check.md`, parts "Before you start" and 1. A free signature lasts seven days: install the same IPA again
over the app before then. Nothing on the phone is lost.
