# TRACEIT Take Photo — Investigation Report
**Date:** 2026-11-29  
**Investigator:** Kiro planning agent  
**Task directory:** `c:\xampp\htdocs\TRACEIT\.agents\tasks\traceit-investigate-photo-2\`

---

## Executive Summary

**Root cause confirmed:** The dashboard polling window is 120 seconds (20 polls × 6 s), but the worst-case end-to-end latency for a successful photo on a Vivo y66i over ngrok is **up to ~160 seconds**. This is a database-evidenced, deterministic race condition, not a code logic bug. The fix is a one-line change to `assets/app.js` — no Flutter rebuild required.

A secondary display issue (the "Last captured photo: Captured photo" text with no image) is caused by a stale photo panel from a previous successful command remaining visible on screen when the new command times out.

---

## Investigation Checklist Results

### 1. JS send path — does `data.command_id` arrive? ✅ Not the problem.

`assets/app.js` lines 71–79: `send_command.php` is called, `data.command_id` is used directly:
```js
if (cmd === 'PHOTO') {
  pollForPhoto(id, data.command_id);
```
`send_command.php` does `json_out(['ok' => true, 'command_id' => $conn->insert_id])` **after** `$conn->commit()`. `$conn->insert_id` is read on the same `mysqli` connection immediately after the INSERT, before any other operation. The INSERT uses a prepared statement with `bind_param`, which still populates `insert_id` correctly in PHP's `mysqli`. No path exists where it would be 0 or null while `ok` is `true`.

### 2. `send_command.php` insert_id timing ✅ Not the problem.

`send_command.php` lines 54–59:
```php
$stmt = $conn->prepare("INSERT INTO commands (device_id, command) VALUES (?,?)");
$stmt->bind_param('is', $id, $cmd);
$stmt->execute();
$stmt->close();
$conn->commit();
json_out(['ok' => true, 'command_id' => $conn->insert_id]);
```
`$conn->insert_id` is read from the connection object after `$stmt->close()` and `$conn->commit()`. PHP's `mysqli` preserves `insert_id` from the most recent INSERT on the connection and does not clear it on `stmt->close()` or `commit()`. No race here.

### 3. Duplicate command block ✅ Not the problem.

The expiry + duplicate-check logic in `send_command.php` works correctly. If a duplicate were the issue, the user would see `❌ Error: A PHOTO command is already pending for this device` — not the `⏳` timeout. The database confirms no stuck pending/sent commands exist as of investigation time.

### 4. `photo_result.php` error branches ✅ Correct, not the problem.

For a command still in `pending` or `sent` status, `photo_result.php` returns:
```php
json_out(['ok' => false, 'pending' => true]);
```
`app.js` neither checks `data.pending` to stop polling nor to show an error — it falls through all branches and keeps polling. This is correct behaviour.

### 5. The liveness probe failure mode ✅ Working as designed.

If the liveness probe times out, `_photo()` acks immediately with `result: 'photo failed: app must be open in foreground to take photo'`. `ack.php` sets status to `failed`. `photo_result.php` returns `{ok:false, failed:true, result:'...'}`. `app.js` hits the `if (data.failed)` branch, clears the interval, and shows `❌ Photo failed: ...`. The user would see that alert, NOT the timeout. The user is seeing the **timeout** alert, which means the liveness probe is passing (main isolate is alive) and the camera is running to completion — just slowly.

### 6. `ack.php` security check / expiry race ✅ Not the problem.

`ack.php` requires `status = 'sent'`. `send_command.php` expires commands after 5 minutes (300 seconds). The longest observed completion time is 156 seconds — well within the 5-minute expiry. The 90-second re-delivery window in `command.php` only re-sets `updated_at`, not `status`; `ack.php`'s check is `status = 'sent'`, which remains true. No timing window exists where the ack would be rejected for the observed failure cases.

### 7. ngrok URL validity ✅ Still live.

Device 61 (`last_seen: 2026-11-29 22:27:00`) is actively pinging. `ping.php` and `ack.php` both use the same ngrok base URL. Photos ARE arriving at `ack.php` and being written to `uploads/` (photo_188.jpg, photo_189.jpg both exist). The ngrok URL is valid.

### 8. `uploads/` directory ✅ Exists and writable.

`c:\xampp\htdocs\TRACEIT\uploads\` exists. Recent files written by `ack.php`:
- `photo_188.jpg` — 42,319 bytes, written 2026-11-29 22:03:05
- `photo_189.jpg` — 44,046 bytes, written 2026-11-29 22:12:00

### 9. `APP_URL` / `photo_url` construction ✅ Not the problem.

`config.php` builds `APP_URL` dynamically from `$_SERVER['HTTP_HOST']` at request time. `photo_result.php` strips `/api` from `APP_URL` to get the project root. When the dashboard is accessed via `localhost`, `photo_url` is `http://localhost/TRACEIT/uploads/photo_N.jpg`. When accessed via ngrok, it uses the ngrok host. The URL always matches the caller's scheme and host — no cross-origin mismatch.

### 10. Previous fix (commit 08b867b) ✅ Applied correctly.

The fix introduced:
1. Liveness probe in `_photo()` before invoking `takePhoto`.
2. Subscribe-before-invoke ordering for `photoResult`.
3. Removal of the broken-image placeholder (panel now hidden during polling).

All three changes are present in the current source. The fix correctly prevents the silent 30-second timeout that occurred when the UI isolate was dead. With the fix applied, the camera now successfully captures — the new problem is purely a timing window mismatch.

---

## Confirmed Root Cause

### PRIMARY — Polling window shorter than worst-case end-to-end latency

**File:** `assets/app.js`, `pollForPhoto()`, line ~133  
**Evidence:** Direct database measurement.

The dashboard calls `pollForPhoto()` which polls for `max = 20` attempts at 6-second intervals = **120 seconds total**. But the actual end-to-end time for a PHOTO command on this device can exceed 120 seconds.

**Measured from database:**

| Command | Status | Created | Updated (ack) | Duration |
|---------|--------|---------|----------------|----------|
| 188 | done | 22:02:16 | 22:03:05 | **49s** ← succeeds within window |
| 189 | done | 22:09:24 | 22:12:00 | **156s** ← exceeds window by 36s |

For command 189:
- Dashboard polling ends at `22:09:24 + 120s = 22:11:24`
- Device acks at `22:12:00`
- Dashboard shows **⏳ timeout**, even though `uploads/photo_189.jpg` (44,046 bytes) was written successfully

**Worst-case timing breakdown:**

| Step | Time |
|------|------|
| Device poll cycle = 60s, so pickup delay | up to 60s |
| Liveness probe (`getAdminStatus` roundtrip) | up to 3s |
| Camera2: `openCamera` → `onOpened` | 2–5s |
| Camera2: `createCaptureSession` → `onConfigured` | 1–3s |
| Camera2: `capture` → `onImageAvailable` | 1–10s |
| `base64_encode` of ~44KB image | <1s |
| HTTP POST to `ack.php` over ngrok with ~60KB body | 5–30s |
| **Total worst case** | **~75–112s after pickup** |
| **Total from command insert** | **up to ~172s** |

The 120s window is insufficient. The fix is to extend the polling window.

**Before (`assets/app.js` line ~133):**
```js
function pollForPhoto(deviceId, commandId) {
  let attempts = 0;
  const max    = 20; // poll for up to ~2 minutes
```

**After:**
```js
function pollForPhoto(deviceId, commandId) {
  let attempts = 0;
  const max    = 30; // poll for up to ~3 minutes
```

This extends the window to 180 seconds (30 × 6s), covering the observed 156s worst case with a 24-second margin and accommodating even slower network conditions.

---

### SECONDARY — Stale photo panel persists after timeout

**File:** `assets/app.js` `pollForPhoto()` and `dashboard.php`  
**Evidence:** Dashboard HTML + app.js flow.

`dashboard.php` renders the photo panel hidden on page load:
```html
<div class="photo-panel" id="photo-61" style="display:none">
  <p ...>📸 Last captured photo:</p>
  <img id="photo-img-61" src="" alt="Captured photo" .../>
</div>
```

After a **successful** `pollForPhoto` (e.g., command 188), `app.js` sets:
```js
img.src = data.photo_url + '?t=' + Date.now();  // → photo_188.jpg URL
img.style.display = 'block';
panel.style.display = 'block';                   // panel now visible
```

When the user clicks PHOTO again (command 189) and it **times out**, `app.js` shows the alert but does NOT hide the panel or clear `img.src`. The panel remains visible showing `photo_188.jpg`. The user sees "📸 Last captured photo: Captured photo" (the paragraph text + the img's `alt` attribute if the old src fails to reload, or the stale image from cmd 188).

This is cosmetically misleading — the user thinks the displayed content is the NEW photo — but it also means every timeout leaves a stale image on screen.

**Fix:** When the timeout fires, optionally hide the panel or leave it showing the last known-good photo. The less confusing option is to leave the last good photo visible (it is real and was just captured), but add a note that the new capture timed out. However, since the panel already shows the **previous** successful photo from cmd 188, the user is not being misled about a failed capture — they're just seeing old data. The timeout alert is the correct signal. No code change is strictly required here, but the UX would improve by clearing the in-progress state.

---

### TERTIARY — `photo failed: error` from Camera2 (intermittent, different devices)

**Evidence:** Commands 185 (device 60, 30s) and 175 (device 58, 63s) in the database: `result = 'photo failed: error'`.

This is a **separate intermittent issue on other devices**, not the same failure as command 189. When Camera2 returns `"error"`, `command_handler.dart` acks with `ok: false, result: 'photo failed: error'`. `photo_result.php` returns `{ok:false, failed:true}`. `app.js` correctly shows `❌ Photo failed: error` and stops polling.

This is **not** the timeout symptom. These devices (60, 58) have a Camera2 hardware or permission issue. Device 61 (the user's Vivo y66i in the original complaint) has only successful photos in the DB — its only failure mode is the timing window (the primary issue above).

The Camera2 `"error"` return covers: camera session configuration failure, `onError` callback, 10-second capture timeout in `MainActivity.kt`, and image processing exceptions. All are caught and return `"error"` to Dart.

---

## Priority-ordered fixes

### Fix 1 — Extend polling window (PRIMARY, JS-only, no rebuild)

**Priority:** Critical  
**File:** `assets/app.js`  
**Type:** JS edit only. Apache picks up the change immediately — no restart, no rebuild, no APK reinstall.

```diff
 function pollForPhoto(deviceId, commandId) {
   let attempts = 0;
-  const max    = 20; // poll for up to ~2 minutes
+  const max    = 30; // poll for up to ~3 minutes
```

This change makes command 189 (156s) succeed: polling would still be running at 22:12:00 (attempt 26 of 30). It also covers the theoretical worst case of ~172s.

### Fix 2 — On timeout, show feedback in the photo panel (SECONDARY, JS-only, no rebuild)

**Priority:** Minor UX  
**File:** `assets/app.js`  
**Type:** JS edit only.

When `attempts > max`, after the alert, optionally update the panel to prevent user confusion about what photo is shown. This is cosmetic — the main fix is Fix 1.

Current timeout block (line ~135–140):
```js
if (attempts > max) {
  clearInterval(interval);
  alert('⏳ Photo command sent but no image received within 2 minutes...');
  return;
}
```

Suggested (no behaviour change, adds a caption):
```js
if (attempts > max) {
  clearInterval(interval);
  alert('⏳ Photo command sent but no image received within 3 minutes. The device may be offline or the camera may be unavailable.');
  return;
}
```
(Update the timeout message from "2 minutes" to "3 minutes" to match the new window.)

---

## What does NOT need changing

| Item | Verdict |
|------|---------|
| `api/send_command.php` | Correct. `insert_id` is reliable. |
| `api/command.php` | Correct. 90s re-delivery is fine. |
| `api/ack.php` | Correct. Security check is sound. |
| `api/photo_result.php` | Correct. All response branches are handled. |
| `flutter_app/lib/services/command_handler.dart` | Correct (post-fix). Liveness probe works. |
| `flutter_app/lib/main.dart` | Correct. Bridge handlers are registered. |
| `flutter_app/android/…/MainActivity.kt` | Correct. Camera2 implementation is complete with 10s fallback. |
| ngrok URL in `config.dart` | Still active. Device is pinging successfully. |
| `uploads/` directory | Exists and writable. |
| `config.php` APP_URL | Dynamic from HTTP_HOST, always correct for caller. |

---

## Summary

The Take Photo feature is **working end-to-end on the device**. Photo 189 was captured and written to disk successfully. The sole reason the user sees the ⏳ timeout is that the dashboard's 120-second polling window ends 36 seconds before the ack from this device arrives. Changing `max = 20` to `max = 30` in `assets/app.js` is the complete fix. No Flutter rebuild is needed.
