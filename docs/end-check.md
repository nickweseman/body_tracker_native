# End check

One session of about 90 to 120 minutes, then a few checks that happen by themselves over the next days. Write down
the number of each step that does not do what it says, with one line or a screenshot. Only those get fixed and
tested again.

Labels in **bold** are what the screens say. Until this passes, the web app, Bluefy and the PC listener stay as they
are: delete nothing.

## Before you start (15 minutes, any time)

**You need:** iPhone and Watch charged, iOS and watchOS 26 or later, **a USB cable that carries data** (your USB-A→C
cables only charge; the C→C ones work, so use a computer with a USB-C port or an adapter), both scales, about ten
barcoded packages, and a second person or some weights for step 24.

**A. Download the app.** Open <https://github.com/nickweseman/body_tracker_native/actions/workflows/ios.yml>, click
the newest green run on `master`, and download **ipa** at the bottom (your browser asks where to save it). Unzip it.
You want `BodyTracker.ipa`. The others are for later:

| File | Use it when |
| --- | --- |
| `BodyTracker-phone-only.ipa` | WatchBridge cannot install the Watch part, or you want WatchBridge or SideStore to renew it by itself |
| `BodyTracker-ask.ipa` | Step 20 |
| `BodyTracker-unsigned.ipa` | WatchBridge refuses `BodyTracker.ipa` |

All four have the same bundle ID: installing one over another keeps your data.

**B. Turn on the server part, on the PC that runs Body Tracker.** This is the first time any of it touches your
real data. `deploy.ps1` makes a database backup first and stops if that fails. In the `calorie_tracker` folder:

```powershell
git fetch; git switch native-backend; git pull; npm ci
```

Open `.env`, add the line `NATIVE_ENABLED=true`, save. Then:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\deploy.ps1
```

Expect `DEPLOY OK`. Open the web app: everything looks as before, and Settings has a new card **iPhone app**.
Cloudflare needs nothing: the app uses `/v1/…`, which already passes Access and asks for its own token.

*To undo:* remove the line from `.env` and run `scripts\restart-server.ps1`. The new tables stay behind, unused.
To remove those too, see "Undoing everything" at the end.

## 1. Install (20 minutes)

WatchBridge and Developer Mode are the same as for Lift Log: `docs/device-session.md` in `lift_log_native`, sections
"Before the session" and "Set up".

| # | Do this | Expect | For |
| --- | --- | --- | --- |
| 1 | WatchBridge: note the **App IDs** count. **Choose IPA** → `BodyTracker.ipa` → **Sign and install**. Then note the count again | Both apps installed. Five App IDs used, two of three app slots | A2 |
| 2 | Open Body Tracker on the iPhone. If it says untrusted: Settings → General → VPN & Device Management → Trust | "Connect to Body Tracker" | A2 |
| 3 | On the PC, web app: Settings → **iPhone app** → **Pair an iPhone**. Copy the link to the phone, paste it, tap **Connect** | Today, with today's real food | B1 |
| 4 | More tab → **This iPhone** → **Diagnostics**. Screenshot | The App Group and the Apple Health line. **If Health says it is not in the signature, skip part 4.** See "If Apple Health is missing" | A3 |
| 5 | Close the app fully (swipe it away). Time from tapping the icon until Today can be used. Five times | Middle value 2 seconds or less | B7 |

## 2. Food (20 minutes)

| # | Do this | Expect | For |
| --- | --- | --- | --- |
| 6 | Log one food in the app, then look at the web app on the PC, and ask one of your AI apps for today's food | There once, everywhere | B1 |
| 7 | Scan ten different packages with the barcode button | Nine or more found on the first try, in about 3 seconds. Note any that were wrong | C7 |
| 8 | Add a food and use the ESN00 scale: weigh, tare, lift off, change the unit, then type over the number | Live grams; the number stays after lifting off; typing stops the scale from changing it. Never opened Bluefy | A8 |
| 9 | Hold-to-talk or **Say it**: name two usual foods and something new | Usual foods logged with your own values; the new one waits for approval | D2 |
| 10 | Share a photo of a meal from Photos → **Body Tracker**, then open the app | The meal scan opens with that photo | D4 |
| 11 | Airplane mode on. Log a weight in **Weigh Now** → **Type a weight**, and a usual food from the widget (step 13 adds it). Look at **This iPhone** | Both waiting, with the reason | B5 |
| 12 | Still offline: try to log a food on the normal Add screen | It says it failed. Nothing is silently kept | B5 |
| – | Airplane mode off, open the app | Both arrive once. Delete the test weight | B5 |

## 3. Widget, Action Button, Watch (15 minutes)

| # | Do this | Expect | For |
| --- | --- | --- | --- |
| 13 | Add the medium Body Tracker widget to the Home Screen | Same calories and protein left as in the app, planned meals counted | A3, C6 |
| 14 | Plan a meal, then tap it on the widget. Then a usual food | Each logged once; numbers change. **This iPhone** can undo both | C6 |
| 15 | Settings → Action Button → Controls → Body Tracker **Voice Log**. Swipe the app away, press the button, say or type a food | Logged once | D3 |
| 16 | Watch: open Body Tracker, tap a usual food, then **Undo** | A tap on the wrist, the total changes, and back. The web app agrees | A9, D1 |
| 17 | Watch: put the Body Tracker complication on a face | Your numbers, not just the name | A9 |
| 18 | Watch: **Say it** with one usual food | The right food | D2 |

## 4. Body scale (20 minutes)

First: **This iPhone** → pair the body scale as it says there, standing on it once.

| # | Do this | Expect | For |
| --- | --- | --- | --- |
| 19 | **Weigh Now** open: step on | The number settles, is saved once, a tap in the hand. The PC may hear it too: still one weigh-in | A6 |
| 20 | Ten times: open another app, lock the phone, wait a minute, step on and off. Then look in the web app | Nine or more captured without opening Body Tracker. Turn the PC listener off for this, or look at the source, which must say iPhone | A7 |
| 21 | Swipe the app away and step on | Nothing captured. The card must say that capture may be off, not that it is on | A7 |
| 22 | Optional, 10 minutes: install `BodyTracker-ask.ipa` over it, **This iPhone** → **Set up with iOS**, pick the scale, repeat 21 | If the scale is found and 21 is captured, keep this version. If not, install `BodyTracker.ipa` again | A7 |
| 23 | Delete the test weigh-ins | | |
| 24 | Someone else on the scale, or you with a 10 lb weight | "Held", not in your weight. **Discard** it | B4 |

## 5. Apple Health (20 minutes)

| # | Do this | Expect | For |
| --- | --- | --- | --- |
| 25 | **This iPhone** → **Apple Health** → allow writing, then reading. Turn on everything in both lists | No body fat, lean mass or BMI in either list | C8 |
| 26 | **Diagnostics** → **Test Apple Health**. Screenshot | Every line passes. It also says whether a grouped food entry works | A4 |
| 27 | Back in Apple Health, read **One writer** | VeSync listed, or no writer, or "cannot tell". **Do not turn on writing yet if VeSync still writes food:** turn that off in the VeSync app first (food, body fat and BMI. Weight can stay on until cutover) | C5 |
| 28 | **Write to Apple Health** → on → **Turn on writing** | | A4 |
| 29 | Log a food, tap **Sync now**, look in the Health app → Browse → Nutrition → Dietary Energy → Show All Data | Your food at its meal time, source Body Tracker | A4 |
| 30 | Swipe Body Tracker away. On the PC, change that food's grams; delete another. Open the app, **Compare this day** | Every line matches | C2 |
| 31 | Compare steps, sleep, resting heart rate and workouts for yesterday with the Health app | Steps within 1%, sleep within 5 minutes. Calories left did not move | C4 |
| 32 | Leave the app in the background. Add a weight by hand in the Health app. Wait 15 minutes, do not open the app, look in the web app. Then delete that weight in Health | It arrives by itself. Note how long it took | A5 |

## 6. By itself, over the next days

| When | What | For |
| --- | --- | --- |
| 3 mornings | Weigh yourself as usual, app not opened. One weigh-in each day, source shown | B3 |
| One evening | Cook a real meal with only this app and the food scale | B2 |
| After one normal day | **Compare this day** for that day: all lines match | C1 |
| Once | Body scale with phone off and PC listener off, then open the VeSync app, then this app: weigh-in arrives once, marked VeSync | C3 |
| Day 6 or 7 | Install the same IPA again over the app. Still paired, widget and Watch work, scale still captured | D6 |

## If Apple Health is missing

WatchBridge 0.1.10 registers App Groups for the app but, as far as its source shows, not Apple Health. Then the app
says so and leaves Health out; everything else works. Your choices: the $99 Apple Developer Program (certain), a
paid signing service that confirms Health in writing first, or go on without it. Nothing needs to be rebuilt.

## Cutover (yours, after everything above has passed)

14 mornings in a row captured by any source, food scale only in this app, one day of matching totals, one renewal
survived. Then: delete the Bluefy shortcut, turn off VeSync's weight writing, and tell the agent to merge
`native-backend` into `master` of `calorie_tracker`.

## Undoing everything

The web app keeps working the whole time. To take out the server part completely, on the PC:

```powershell
Stop-ScheduledTask -TaskName 'BodyTracker-Server'
```

```powershell
npm run db:rollback:native --workspace @eats/api
```

```powershell
git switch master; npm ci; powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\deploy.ps1
```

The rollback was tested on a database with invented data, along with restoring the backup.
