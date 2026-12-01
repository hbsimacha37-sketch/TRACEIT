# TRACEIT — Take Photo Fix: Final Report

**Date:** 2026-11-29  
**Status:** Fix implemented and reviewed — APPROVED

---

## 1. Confirmed Root Cause

**File:** `assets/app.js`  
**Function:** `pollForPhoto()`  
**Root cause line (before fix):** `const max = 20; // poll for up to ~2 minutes`

The photo pipeline was working correctly end-to-end. The Vivo y66i captured the photo and POSTed it back via ngrok, but the dashboard had already stopped waiting. Database evidence from command 189 shows the full round-trip took **156 seconds**: up to 60 s device poll cycle + Camera2 open/capture + base64 encode + ngrok HTTP POST. The previous polling window was only **120 seconds** (20 attempts × 6 s each), so the dashboard stopped at 22:11:24 while the photo arrived on disk at 22:12:00 — 36 seconds too late. No logic was broken anywhere in the stack.

---

## 2. Files Changed

Only one file was modified:

### `assets/app.js`

#### Change 1 — Polling count (extends the wait window)

**Before:**
```js
const max    = 20; // poll for up to ~2 minutes
```

**After:**
```js
const max    = 30; // poll for up to ~3 minutes
```

Effect: polling window extended from 120 s to 180 s (30 × 6 s), covering the observed 156 s worst case with 24 s of margin.

---

#### Change 2 — Timeout alert message (keeps UI text accurate)

**Before:**
```
'⏳ Photo command sent but no image received within 2 minutes...'
```

**After:**
```
'⏳ Photo command sent but no image received within 3 minutes...'
```

Effect: the message the user sees if polling does time out now correctly reflects the 3-minute window.

---

No other files were changed. `send_command.php`, `ack.php`, `photo_result.php`, `command_handler.dart`, `main.dart`, and `MainActivity.kt` are all correct and were not touched.

---

## 3. Do You Need to Rebuild and Reinstall the APK?

**No.**

Both changes are in `assets/app.js`, a static file served directly by Apache (XAMPP). The browser fetches it fresh on each page load. No Flutter/Dart code was modified. You do **not** need to run `flutter build apk --release` or reinstall anything on the device.

---

## 4. Manual Steps Required

1. **Hard-refresh the dashboard in your browser** (`Ctrl + Shift + R` or `Ctrl + F5`) to ensure the browser loads the updated `app.js` and not a cached copy.
2. **Test a Take Photo command** from the dashboard. You now have a 3-minute (180-second) window before the timeout message appears.

That is all. No server restart, no database change, no APK rebuild is needed.

---

## 5. Reviewer Note — Thin Margin

The reviewer flagged one point worth knowing: the theoretical worst-case breakdown (60 s poll cycle + Camera2 + encode + ngrok) adds up to roughly 172 s, leaving only 8 s of ceiling margin at 180 s. The fix is approved and covers the measured worst case, but if ngrok latency spikes or the device takes longer to wake the camera on a future command, the 3-minute window could be exceeded again. If that happens, raising `max` from 30 to 35–40 (210–240 s) in `assets/app.js` is the fix — it costs nothing on fast completions because the polling interval clears immediately on success.
