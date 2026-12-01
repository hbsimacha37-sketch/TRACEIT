# Review: TRACEIT Take Photo Fix
**Commit:** `08b867b` — "fix: photo command liveness probe + hide broken-image placeholder"  
**Files changed:** `flutter_app/lib/services/command_handler.dart` (new), `assets/app.js` (new)

---

## Evidence Summary

### Change 1 — `command_handler.dart`: main-isolate liveness probe before `takePhoto`

**Root cause addressed:** Investigation Finding 2. When the main isolate (UI thread) is killed by the OS (screen off, backgrounded), `service.invoke('takePhoto')` delivers the event into the void. The background service's 30-second `firstWhere` timeout fires, `Api.ack` sends `result: 'photo failed: TimeoutException...'`, the command is marked `failed`, and the dashboard polls silently for 2 minutes before showing the timeout message. The user never saw a meaningful error.

**Mechanism of the fix:** `_photo()` now registers a `service.on('adminStatusResult')` subscriber and fires `service.invoke('getAdminStatus')` before touching `takePhoto`. The main isolate's `getAdminStatus` listener (registered unconditionally in `main.dart` line 78 at app start) calls `MethodChannel('traceit/admin').invokeMethod('isAdmin')` and emits `adminStatusResult`. If no reply arrives within 3 seconds, the probe returns `false`, `_photo()` acks immediately with `'photo failed: app must be open in foreground to take photo'`, and the dashboard stops polling with a clear error message rather than a 2-minute wait.

**Pattern reuse verified:** The probe uses an identical `Completer + StreamSubscription + 3-second timeout` pattern to `_getAdminStatus()` in `background_service.dart` (lines 66–83), which is already exercised on every 60-second location ping and confirmed working by prior verification. The event names (`getAdminStatus` / `adminStatusResult`) match the listener in `main.dart` lines 78–87 exactly.

**Race with periodic timer:** `_sendLocation` (which calls `_getAdminStatus`) and `_pollCommands` (which may call `_photo`) are called sequentially with `await` inside the same `Timer.periodic` callback — `_sendLocation` completes before `_pollCommands` starts. Two concurrent `adminStatusResult` subscriptions within a single timer tick are therefore not possible. The main isolate also cancels the sub after the first reply, so no stale subscriber lingers.

**Subscribe-before-invoke ordering:** The result subscription on `'photoResult'` is established before `service.invoke('takePhoto')` is called (`command_handler.dart` lines 118–122), closing the pre-existing race where a fast main-isolate response could arrive before `firstWhere` started listening.

**Command filtering by `command_id`:** The `firstWhere` predicate filters `data['command_id'] == id` (line 119), so a stale `photoResult` from a prior command cannot satisfy this subscription.

**All failure paths ack correctly:** camera permission denied → ack `failed`; probe timeout → ack `failed`; `b64` empty/`'error'`/`'permission_denied'` → ack `failed`; `TimeoutException` on 30-second wait → caught by outer `catch (e)` → ack `failed`. Every path posts an ack, so `commands.status` always transitions out of `'sent'`, unblocking re-issue.

**No unrequested behavior added:** `_lock`, `_ring`, `_wipe` are unchanged from the investigation's described behavior. No new imports — `dart:async` was already required by the file.

---

### Change 2 — `app.js` `pollForPhoto`: remove broken-image placeholder

**Root cause addressed:** Investigation Finding 3. The prior version showed `panel.style.display = 'block'` and cleared `img.src = ''` immediately when polling started, before any result arrived. This put a broken-image icon on screen for the full polling window.

**Fix verified:** The two lines are absent from `pollForPhoto` (lines 143–147 of the new file contain only the `panel`/`img` variable declarations and a comment). The panel is shown only inside the `data.ok && data.photo_url` branch (line 170: `if (panel) panel.style.display = 'block'`). `img.src` is set only after the URL is confirmed (line 167).

**Failure branching verified against `photo_result.php`:**

| `photo_result.php` response | `app.js` branch | Outcome |
|---|---|---|
| `{ok:true, photo_url:...}` | `data.ok && data.photo_url` | Panel shown, image displayed |
| `{ok:false, failed:true, result:...}` | `data.failed` | Polling stops, alert shown |
| `{ok:false, pending:true}` | neither branch | Polling continues |
| `{ok:false, error:..., pending:undefined}` | `data.error && !data.pending` | Polling stops, alert shown |

All four response shapes from `photo_result.php` are handled correctly. `data.pending` is `undefined` (falsy) when absent, so `!data.pending` is `true` for the unauthorized/not-found/file-missing error cases — polling correctly stops for those.

---

### Full flow coherence after the change

Dashboard → `send_command.php` (INSERT `pending`) → `command.php` poll (→ `sent`) → `CommandHandler._photo()`:
1. Camera permission check.
2. Liveness probe → main isolate responds within 3 s → proceed.
3. Subscribe `photoResult`, invoke `takePhoto`.
4. Main isolate: `MethodChannel capturePhoto` → `MainActivity.kt` Camera2 → base64 JPEG → emit `photoResult`.
5. `Api.ack(ok:true, imageBase64:..., deviceUid:uid)` → `ack.php` verifies `device_uid`, sets `done`, writes `uploads/photo_{cid}.jpg`.
6. `photo_result.php` returns `{ok:true, photo_url:...}`.
7. `pollForPhoto` receives success → sets `img.src`, shows panel.

Each step's field names, status strings, and file paths are consistent across all files (verified in prior investigation Finding 7, confirmed unchanged in this commit).

---

### Findings not addressed by this commit (out of scope per investigation)

- **Finding 1 (Critical — deployment):** The debug APK (`app-debug.apk`, built 23/11) may still be installed on the device. It lacks `camera` foreground service type. This is a deployment action, not a code change, and is correctly out of scope for this commit. The source (`AndroidManifest.xml`, `background_service.dart`) is already fixed. The release APK must be installed on the device.
- **Finding 6 (Minor):** `photo_url` is `localhost`-relative when accessed locally. No code change needed; already correctly handled via `HTTP_HOST`.

---

## Verdict

**APPROVED.** No blockers. Both changes correctly address their identified root causes, the full Take Photo path is coherent end-to-end, no existing functionality is broken, and no unrequested behavior was added.
