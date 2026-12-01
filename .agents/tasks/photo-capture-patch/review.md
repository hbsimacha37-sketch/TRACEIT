# Photo Capture Patch — Code Review

**Commit:** `4f99e48` — fix: photo capture patch - end to end camera to upload  
**Reviewer pass:** 1 (initial)  
**Verdict:** APPROVED

---

## Evidence Summary

### a. `probeLiveness` guard removed from `_photo()`

Confirmed. `command_handler.dart` lines 63–109 in the new state contain no reference to `probeLiveness`, `probeCompleter`, `probeSub`, or `probeLivenessResult`. The method goes directly from the permission check to subscribing on `photoResult` and invoking `takePhoto`. The root cause is fully addressed.

The `probeLiveness` listener was also removed from `main.dart` `_registerMainIsolateHandlers()` (lines 85–90 in the before-state, absent in the after-state). The function still registers `takePhoto`, `doLock`, `doWipe`, and `getAdminStatus` listeners — the liveness probe listener is the only deletion.

### b. `BackgroundCameraPlugin.kt`

The file is 111 lines. Checked each requirement:

- **No `runOnUiThread`:** Confirmed. `grep runOnUiThread BackgroundCameraPlugin.kt` returns no matches. All Camera2 callbacks are dispatched on the `HandlerThread` (`handler`).
- **`sent` guard:** Confirmed. `var sent = false` is declared at line 44. Every code path that calls `result.success(...)` checks `if (!sent)` and sets `sent = true` atomically within a single handler thread before calling. The timeout (`handler.postDelayed(10 s)`) also gates on `!sent`. Because all callbacks run on the same `HandlerThread` looper, there is no cross-thread data race on `sent`.
- **10-second timeout:** Confirmed at `handler.postDelayed({ if (!sent) { sent = true; result.success("error") } }, 10_000)`.
- **Proper cleanup:** `finish()` closes session, camera device, and image reader, then calls `thread.quitSafely()`. All error branches (`onConfigureFailed`, `onDisconnected`, `onError`, inner catch) call either `finish()` or the equivalent inline cleanup before the `sent` guard.

One note: `BackgroundCameraPlugin` registers on `traceit/camera` and is registered on the foreground engine by `MainActivity`. It is not called from any Dart code path in this patch — the photo flow goes through `traceit/admin`'s `capturePhoto` handler in `MainActivity`. The plugin is therefore dormant but harmless: its channel is registered and callable if a future path uses it.

### c. LOCK, RING, WIPE, GPS paths unmodified

`_lock`, `_ring`, `_wipe` in `command_handler.dart` are identical to the pre-patch state. The diff touches only `_photo` (deletion of the probe block). `_sendLocation` lives in `background_service.dart`, which is not in the diff. `main.dart` changes are limited to removing the six-line `probeLiveness` listener block; `doLock`, `doWipe`, `getAdminStatus`, and `takePhoto` listeners are present and unchanged.

### d. `config.dart` server URL

`config.dart` is not in the diff. The current file contains `_defaultBaseUrl = 'https://cozily-wired-isolated.ngrok-free.dev/TRACEIT'` with no changes from the patch. Confirmed unmodified.

### e. Ack payload format preserved

`command_handler.dart` line ~89–94:
```dart
await Api.ack(
  id: id,
  ok: true,
  result: 'photo captured',
  imageBase64: 'data:image/jpeg;base64,$b64',
  deviceUid: uid,
);
```
`Api.ack` maps `imageBase64` to the `'image'` key in the POST body (api.dart line ~79). The `data:image/jpeg;base64,` prefix is prepended in Dart before passing to the API, identical to the documented required format.

### f. Build evidence

Commit message records: `flutter build apk --release -> SUCCESS (51.6 MB, 0 errors, 2 pre-existing warnings)`. The two warnings (unused import, unnecessary import) are pre-existing and unrelated to this patch.

### g. `AndroidManifest.xml`

`AndroidManifest.xml` is not in the diff — the file was not modified by this patch. The manifest already declares `CAMERA`, `FOREGROUND_SERVICE_CAMERA`, and `foregroundServiceType="location|dataSync|camera"` on the background service, which are the prerequisites for camera use from a foreground service. No new permissions or components are needed.

---

## Findings

No blockers found.
