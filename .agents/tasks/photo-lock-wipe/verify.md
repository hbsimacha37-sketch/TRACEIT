# Verification Summary — PHOTO capture + LOCK/WIPE Device Admin wiring
## Iteration 3 (review findings fixed)

---

## Files changed

| File | What changed |
|---|---|
| `flutter_app/android/app/src/main/kotlin/com/traceit/app/MainActivity.kt` | (1) Removed dead `import java.util.concurrent.Executors`. (2) Replaced inline `camera.close()`/`imageReader.close()` blocks in `onDisconnected` and `onError` with `cleanup(null, camera)` calls, so the `HandlerThread` is always quit in every error path. |
| `flutter_app/lib/screens/setup_screen.dart` | Reordered `requestAdmin` call to fire *after* `Navigator.pushReplacement` completes (with a 300 ms delay). This prevents the system Device Admin dialog from being auto-dismissed on Android 12+ and OEM builds where replacing a Flutter route while a child Activity is foregrounded can dismiss the dialog. |

Changes from iteration 1/2 that remain in place (not re-touched in iteration 3):
- `pubspec.yaml`: `permission_handler: ^11.3.1` added under `camera: ^0.10.5+9`
- `MainActivity.kt`: full `capturePhoto` Camera2 pipeline (HandlerThread, ImageReader, cleanup helper, 10-second timeout guard)
- `command_handler.dart`: `_photo`, `_lock`, `_wipe` stubs replaced with real MethodChannel calls and permission checks
- `home_screen.dart`: `_adminActive` state, `isAdmin` query in `_load()`, `_requestAdmin()` method, and tappable admin-status chip

---

## Build command results

### `flutter pub get`
```
Got dependencies!
29 packages have newer versions incompatible with dependency constraints.
```
Exit code: 0 (dependency constraints satisfied, permission_handler 11.4.0 resolved)

### `flutter analyze`
```
Analyzing flutter_app...
No issues found! (ran in 5.6s)
```
Exit code: 0

### `flutter build apk --debug`
```
Running Gradle task 'assembleDebug'...   22.3s
✓ Built build/app/outputs/flutter-apk/app-debug.apk
```
Exit code: 0  
APK path: `flutter_app/build/app/outputs/flutter-apk/app-debug.apk`  
APK size: ~201 MB (201,200,842 bytes)

---

## On-device testing instructions

### Install the APK
```
adb install build\app\outputs\flutter-apk\app-debug.apk
```
Or copy the APK to the device and open it from Files. Enable "Install from unknown sources" in Settings → Security if prompted.

### PHOTO command
1. Open the TRACEIT app and complete setup (or confirm it is already registered).
2. When the Device Admin dialog appears, tap **Activate**.
3. From the web dashboard, send a **PHOTO** command for this device.
4. The app will request camera permission on first use — accept when prompted.
5. Within ~30 seconds a JPEG thumbnail should appear in the dashboard command log.
6. The photo is **not** saved to the device gallery — it is Base64-encoded in the POST body (`"image"` field) and stored server-side by the PHP backend at the `AppConfig.apiAck` endpoint.

**Success ack payload:** `{ ok: true, result: "photo captured", image: "data:image/jpeg;base64,..." }`  
**Failure ack (permission denied):** `{ ok: false, result: "photo failed: camera permission denied" }`  
**Failure ack (hardware error):** `{ ok: false, result: "photo failed: error" }`

### LOCK command
1. Confirm the home screen chip shows **🔒 Admin active** (green). If it shows orange, tap it and activate Device Admin.
2. From the dashboard, send a **LOCK** command.
3. The phone screen should turn off and lock immediately.

**Success ack:** `{ ok: true, result: "locked" }`  
**Failure ack (admin not granted):** `{ ok: false, result: "device admin not active — grant admin first" }`

### WIPE command
> ⚠️ **WARNING — irreversible factory reset. Only test on a wiped/dedicated test device.**

1. Confirm Device Admin is active (green chip).
2. From the dashboard, send a **WIPE** command.
3. The phone will immediately begin a factory reset.

**Success ack:** `{ ok: true, result: "wiped" }`  
**Failure ack (admin not granted):** `{ ok: false, result: "device admin not active — grant admin first" }`

### Device Admin enrollment
1. Uninstall and reinstall the APK.
2. Open the app and complete the Setup screen (enter phone, PIN, tap **REGISTER DEVICE**).
3. After registration the app navigates to the Home screen. Within ~300 ms the system **"Activate device administrator?"** dialog appears on a fully-settled activity — tap **Activate**.
4. The home screen chip immediately turns green (**🔒 Admin active**).
5. On subsequent launches the chip reflects the current admin state; tapping it when inactive re-opens the system dialog.

---

## Where captured photos are stored
Photos are **not** written to the device filesystem or gallery. The Camera2 pipeline captures a JPEG, encodes it as Base64 (`Base64.NO_WRAP`), and returns the string over the MethodChannel. `command_handler.dart` prepends `data:image/jpeg;base64,` and passes it as the `imageBase64` parameter to `Api.ack()`. The PHP backend receives it in the `image` POST field and stores it server-side.
