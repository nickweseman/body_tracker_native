# What the web screens need to work inside the app

Checked with the code as built. "Simulator" is not proof for a real iPhone.

| Need | How it works here | Checked |
| --- | --- | --- |
| Sign-in without Access PIN or cookie | `web/bridge.js` sends `/api/…` through native code, which adds the token. The page never sees it | `tests/bridge.test.mjs`, contract tests, simulator |
| No CORS | Requests come from native code (URLSession), not from the page. The server's CORS is unchanged | simulator |
| Pictures and icons | Bundled ones are relative. Those from the server use the app's own `btimage:` address | simulator |
| FatSecret attribution | The web screens are used unchanged, so it shows wherever it does in the web app. Widget, Watch and intents show only your own foods | read in code |
| Camera and microphone | Barcodes: replaced by Apple's scanner (VisionKit). Hold-to-talk: replaced by a native recorder. Label and meal photos: the page's own file picker | device (steps 7, 9, 10) |
| Uploading photos | The web app sends photos as text (base64 in JSON), which the bridge passes on. Anything else is refused loudly | read in code; device (steps 7, 10) |
| No service worker | Removed at build time, and any old one is removed at start. The IPA check fails if `sw.js` is there | IPA report |
| Which web version is inside | `web/UPSTREAM_COMMIT` pins it; `public/version.txt` is in the app and shown in Settings | IPA report |
| Failed saves are visible | A failed request fails in the page too. Only native logs (widget, Watch, scale, voice, intents) queue | contract tests, device (step 12) |
