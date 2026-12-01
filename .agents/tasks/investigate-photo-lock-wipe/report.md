# Investigation Report — PHOTO, LOCK, WIPE commands & photo storage

## Summary (key findings)

- **PHOTO is NOT implemented.** `_photo` in `command_handler.dart` is a one-line stub that acks `ok:false, result:'photo not yet implemented'`. No Dart code imports or uses the `camera` plugin (`CameraController`/`availableCameras` appear nowhere in `lib/`). The `camera` package is declared in `pubspec.yaml` but is dead weight. The **server side is fully ready**, though: `ack.php` accepts a base64 `image` field and writes it to `uploads/photo_$cid.jpg`; `photo_result.php` serves that file's URL; `dashboard.php` + `assets/app.js` poll and display it. The only missing piece is the actual capture in `_photo`.

- **LOCK and WIPE are stubbed cleanly (no crash), but real lock/wipe is doubly disconnected.** The Dart `_lock`/`_wipe` ack `ok:false` with `'Device lock/wipe requires Device Administrator — not yet implemented'` — so the dashboard gets a clean "failed" result, not a `MissingPluginException`. However, native Kotlin code that *would* implement them **does exist** (`MainActivity.kt` registers a `traceit/admin` `MethodChannel` with `lockNow` and `wipeData` handlers), and Device Admin is wired up in the manifest (`TraceAdminReceiver` + `res/xml/device_admin.xml` with `force-lock`/`wipe-data` policies). Two gaps prevent it working: (1) **no Dart code ever invokes the channel** — a grep for `MethodChannel`/`invokeMethod`/`traceit/admin`/`lockNow`/`wipeData`/`requestAdmin`/`isAdmin` across `lib/**/*.dart` returns **zero** matches; the stubs don't call it; (2) **`requestAdmin` is never called**, so Device Admin is never granted — `dpm.isAdminActive()` would return `false` and `lockNow`/`wipeData` would return `false` even if invoked.

- **Where captured photos go:** the designed path is base64-in-the-ack → filesystem. The app is meant to attach a base64 image to the `ack` JSON (`Api.ack(imageBase64: …)` already supports this); `ack.php` decodes it and saves `uploads/photo_$cid.jpg` (filesystem, **not** the database). `photo_result.php` is a read-only endpoint the dashboard uses to fetch that file's URL. There is **no** `uploads/` directory yet (it is created by `ack.php` on the first successful photo). The app does not upload to `photo_result.php` — that file only reads results back.

> Note on the prior report: `.agents/tasks/investigate-ring-command/report.md` describes an **older** state (ring via `traceit/admin`, no `MainActivity.kt`, `command_handler.dart` importing `api_service.dart`). The codebase has since moved on: ring now uses `audioplayers` with a device-file source, lock/wipe are clean stubs, and `MainActivity.kt` + Device Admin were added. The `fix-ring-build/plan.md` was implemented. This report reflects the **current on-disk** state.

---

## Evidence

### 1. Command dispatch and handlers (current on-disk source)

`flutter_app/lib/services/background_service.dart`
- `_pollCommands()` calls `Api.poll(uid)`, then `CommandHandler.execute(cmd, cmdId)`. Dispatch path is intact and reaches every handler.

`flutter_app/lib/services/command_handler.dart`
- `execute(String cmd, int id)` switch dispatches `LOCK`/`RING`/`PHOTO`/`WIPE`; default acks `ok:false, 'unknown cmd'`; catch-all acks `ok:false, 'handler error: $e'`.
- `_ring` — fully implemented: `AudioPlayer`, `DeviceFileSource` from SharedPreferences `alarm_path` (set by `main.dart`'s `_copyAlarmAsset`), `AssetSource` fallback, 60s auto-stop. Acks `ok:true, 'ringing'`. (Out of scope, but confirmed working/built.)
- `_lock` — **stub**:
  ```dart
  static Future<void> _lock(int id) async {
    await Api.ack(
      id: id, ok: false,
      result: 'Device lock requires Device Administrator — not yet implemented',
    );
  }
  ```
- `_wipe` — **stub**, identical shape, `'Device wipe requires …'`.
- `_photo` — **stub**:
  ```dart
  static Future<void> _photo(int id) async {
    // Camera capture — coming soon
    await Api.ack(id: id, ok: false, result: 'photo not yet implemented');
  }
  ```

### 2. The `ack` API already supports a photo, but no one sends one

`flutter_app/lib/services/api.dart` — `ack({required int id, required bool ok, String? result, String? imageBase64})`:
```dart
final body = <String, dynamic>{
  'command_id': id, 'ok': ok, 'result': result ?? 'done',
};
if (imageBase64 != null) body['image'] = imageBase64;
await http.post(Uri.parse(AppConfig.apiAck), ... body: jsonEncode(body))...;
```
So the upload path is plumbed end-to-end on the app side — but `imageBase64` is **never passed by any caller** (grep for `imageBase64` finds only this definition/assignment in `api.dart`). `_photo` acks without it.

`flutter_app/lib/config.dart` — endpoints include only `apiAck` (no separate photo-upload endpoint), confirming photos are meant to ride on `ack.php`, not a dedicated upload.

### 3. The `camera` plugin is installed but unused

`flutter_app/pubspec.yaml`:
- `camera: ^0.10.5+9` is declared.
- `audioplayers: ^6.0.0`, `path_provider: ^2.1.3` present (for RING).
- **No `permission_handler`** (recursive grep across `**/*.yaml` confirms).

Grep across `lib/**/*.dart` for `CameraController`/`availableCameras`/`package:camera` → **no matches**. The generated `.dart_tool/flutter_build/dart_plugin_registrant.dart` registers `camera_android`/`camera_avfoundation` (the plugin is *installed*), but no app code uses it. So PHOTO capture does not exist in Dart.

### 4. Native lock/wipe exists but is orphaned

`flutter_app/android/.../kotlin/com/traceit/app/MainActivity.kt`:
- `private val CHANNEL = "traceit/admin"` and a `setMethodCallHandler` implementing: `requestAdmin` (launches `ACTION_ADD_DEVICE_ADMIN`), `isAdmin` (returns `dpm.isAdminActive(comp)`), `lockNow` (calls `dpm.lockNow()` if admin active, else `false`), `wipeData` (`dpm.wipeData(0)` if admin active, else `false`), `ring` (native alarm playback). Returns `result.success(...)`.

`.../TraceAdminReceiver.kt` — `class TraceAdminReceiver : DeviceAdminReceiver()` (empty subclass; sufficient).

`.../res/xml/device_admin.xml` — policies: `limit-password`, `watch-login`, `reset-password`, `force-lock`, `wipe-data`, `disable-camera`.

`android/app/src/main/AndroidManifest.xml`:
- `<uses-permission android:name="android.permission.CAMERA"/>` present.
- `TraceAdminReceiver` registered with `android:permission="android.permission.BIND_DEVICE_ADMIN"`, meta-data `android.app.device_admin` → `@xml/device_admin`, intent-filter `DEVICE_ADMIN_ENABLED`. So Device Admin is **configured** in the manifest.
- Foreground service types are `location|dataSync` (no `camera` type) — fine, since capture would run in the background service, not as a camera foreground service.

**Disconnection evidence:** grep across `lib/**/*.dart` for `MethodChannel`/`invokeMethod` → **no matches**; for `traceit/admin`/`lockNow`/`wipeData`/`requestAdmin`/`isAdmin` → **no matches**. The Dart side never calls the channel. Additionally, `requestAdmin` (which would launch the system "Activate device admin" screen) is never invoked from Dart (e.g. `setup_screen.dart` does registration but never requests admin), so even wiring `_lock`/`_wipe` to the channel today would yield `lockNow`/`wipeData` returning `false` until the user grants admin.

### 5. Server-side photo handling is complete and consistent

`api/ack.php`:
```php
$status = $ok ? 'done' : 'failed';
$stmt = $conn->prepare("UPDATE commands SET status=?, result=? WHERE id=?");
...
if ($ok && !empty($in['image'])) {
    $dir = __DIR__ . '/../uploads';
    if (!is_dir($dir)) mkdir($dir, 0755, true);
    $imageData = preg_replace('#^data:image/\w+;base64,#i', '', $in['image']);
    file_put_contents("$dir/photo_$cid.jpg", base64_decode($imageData));
}
```
So: photo arrives as base64 in the `image` field of the **ack**; stored to `<repo>/uploads/photo_<command_id>.jpg` on the filesystem; **not** stored in the DB (the DB only stores `commands.status`/`result`). The data-URI prefix is stripped before decoding.

`api/photo_result.php`:
- Input: `?command_id=<id>`. Requires the row to be `command='PHOTO'` and `status='done'`; if not done returns `{ok:false, pending:true}`; otherwise returns `{ok:true, photo_url:'uploads/photo_<cid>.jpg'}` (relative URL). It is a **read** endpoint — the app never POSTs to it.

`api/command.php`:
- Poll returns oldest `pending` (or stale `sent` older than 90s) command for the device, marks it `sent`, returns `{command, command_id, payload}`. The 90s lease re-delivery (fix-ring-build item #5) is present — un-acked commands are retried, not lost.

`api/send_command.php`:
- `$allowed = ['LOCK','RING','PHOTO','WIPE']`; verifies device ownership + TRACE PIN; inserts a `commands` row. So the dashboard can already issue PHOTO.

### 6. Dashboard display path is complete

`dashboard.php` renders four action buttons (`LOCK`/`RING`/`PHOTO`/`WIPE`) and a hidden `photo-panel` per device with an `<img id="photo-img-<id>">`.

`assets/app.js`:
- Button click → `POST api/send_command.php {device_id, command, pin}`; on `ok` and `cmd==='PHOTO'` → `pollForPhoto(deviceId, command_id)`.
- `pollForPhoto` polls `api/photo_result.php?command_id=<id>` every 6s for up to 20 attempts (~2 min), and on `{ok:true, photo_url}` sets `img.src = photo_url + '?t=' + Date.now()` (cache-bust). So the user-visible flow for a working PHOTO is: click → command sent → panel appears → image loads once the device captures+acks.

### 7. Current PHOTO user experience (because `_photo` is a stub)

1. User clicks PHOTO → `send_command.php` inserts a `pending` PHOTO command.
2. Device polls `command.php`, gets PHOTO → `_photo` acks `ok:false, 'photo not yet implemented'`.
3. `ack.php` sets `commands.status='failed'`, `result='photo not yet implemented'`; the `image` block is skipped (`$ok` is false).
4. Dashboard `pollForPhoto` keeps polling `photo_result.php`; since `status!=='done'` it returns `{ok:false, pending:true}` until the ~2-minute window expires, then the panel stays empty with no error shown.

So today, clicking PHOTO silently never yields an image.

---

## Answers to the brief's questions

1. **PHOTO — does `_handlePhoto` capture?** No. `_photo` (the real name; there is no `_handlePhoto`) is a stub. It uses no camera plugin, does no initialization, has no error handling for camera/permission denial because it attempts no capture. The `camera` dependency is unused. **Gap:** the entire capture body is missing. The plumbing to send the photo back (base64 in the `image` field of `ack.php`) **is** present in `Api.ack` and in `ack.php`, so the "send back" half is done; only capture is missing.

2. **Where do captured photos go?** To the **server filesystem** at `<repo>/uploads/photo_<command_id>.jpg`, written by `api/ack.php` from a base64 `image` field in the ack JSON (not the DB, not `photo_result.php`). `api/photo_result.php` is the read endpoint the dashboard uses to fetch the saved file's URL (`uploads/photo_<cid>.jpg`) once the command is `done`. A user views the photo on the dashboard card (the `photo-panel` `<img>` populated by `app.js`). The `uploads/` directory does not exist yet — `ack.php` creates it on the first successful photo. There is **no mismatch** between app and server: both expect base64-in-ack. The only defect is that the app never produces the base64.

3. **LOCK — current stub state + native support?** Stub confirmed (see §1). Native Kotlin support **does** exist: `MainActivity.kt` implements `lockNow` via `DevicePolicyManager`, Device Admin receiver + `device_admin.xml` (`force-lock`) are registered in the manifest. But it is not wired: Dart never calls the channel, and `requestAdmin` is never called so admin is never granted.

4. **WIPE — same?** Stub confirmed. Native `wipeData` (`dpm.wipeData(0)`) exists in `MainActivity.kt`; `device_admin.xml` declares `wipe-data`. Same disconnection: never invoked from Dart; admin never requested.

---

## Conclusions

- **PHOTO:** server-complete, app-capture missing. This is a single-sided gap (app only). The `camera` plugin and the `imageBase64` ack param are already in place, so implementation is "write the `_photo` body," not "build the pipeline."
- **LOCK/WIPE:** clean stubs today (good — no crash), but the native implementation that was added is effectively dead code. Two things are needed to make them work: (a) Dart handlers that call the `traceit/admin` channel, and (b) a one-time `requestAdmin` flow (plus a UI prompt/setting) so Device Admin is actually active. Order matters: admin must be granted before `lockNow`/`wipeData` will do anything.
- **Photo storage:** filesystem under `uploads/`, keyed by `command_id`, referenced by relative URL. Simple and adequate for this app. No DB storage of image bytes.

---

## Recommendations (implement nothing — for the next step)

1. **Implement `_photo` capture.** Use `package:camera` (already in pubspec): `availableCameras()` → pick the front camera (typical for a recovery/"find my phone" photo) → `CameraController` + `initialize()` → `takePicture()` to a temp file → read bytes → `base64Encode` → `Api.ack(id: id, ok: true, result: 'photo captured', imageBase64: 'data:image/jpeg;base64,$b64')` (the `data:` prefix matches what `ack.php`'s regex strips). Then `ack.php` saves `uploads/photo_$cid.jpg` and the dashboard already polls/displays it.
2. **Handle camera unavailability / permission denial in `_photo`** explicitly: if `availableCameras()` is empty or `initialize()`/`takePicture()` throws, `Api.ack(id: id, ok: false, result: 'photo failed: <reason>')` so the dashboard shows a clear failure instead of hanging in `pending` for ~2 min. Note: there is **no `permission_handler`** in the project and **no runtime CAMERA permission request flow** in Dart. The `camera` plugin requests the CAMERA permission itself on Android when you initialize a controller, but if you want a guaranteed prompt before capture (or background-safe behavior), add `permission_handler` and request `Permission.camera` first. Decide which approach; do not leave it implicit.
3. **Background-isolate caveat for PHOTO:** `_photo` runs in the `flutter_background_service` isolate (same place `_ring` runs). The `camera` plugin binds to the Flutter engine/texture registry; initializing a `CameraController` and `takePicture()` from a background isolate (no UI/texture surface) is **unverified** and historically fragile on Android. Before committing to the `camera` plugin, consider (a) forwarding the PHOTO command to the main isolate via `FlutterBackgroundService().invoke('photo', {...})` and capturing there, or (b) using a native Kotlin capture path through the existing `traceit/admin` `MethodChannel` (e.g. a `capturePhoto` method using `CameraManager`/`ImageReader` for a true background capture). Pick one and verify on the device — a silent failure here would look identical to today's stub.
4. **Wire LOCK/WIPE to the native channel** (the native side is already written): in `_lock`/`_wipe`, `MethodChannel('traceit/admin').invokeMethod('lockNow'/'wipeData')`, and ack based on the returned bool (`true` → `ok:true`, `false` → `ok:false, result:'device admin not active'`). Keep the current stub as the fallback if you decide lock/wipe stay out of scope.
5. **Add a Device Admin grant flow:** call `MethodChannel('traceit/admin').invokeMethod('requestAdmin')` once — best at the end of `setup_screen.dart` registration (after `Storage.setRegistered(true)`) or as a dedicated "Enable device protection" toggle on the home screen. Without it, `lockNow`/`wipeData` always return `false`. Surface `isAdmin` somewhere in the UI so the user (and you) can confirm admin is active. Note `requestAdmin` launches a system activity, so it must run on the main/UI isolate, not the background service.
6. **(Minor, server)** `ack.php` does not check that `command_id` belongs to a PHOTO command before saving `uploads/photo_$cid.jpg`. Harmless today (only `_photo` would send `image`), but if any future handler attaches an image the file naming assumes a single image per command id. Acceptable for now; noted for completeness.

---

## Files referenced

- `flutter_app/lib/services/command_handler.dart` — `execute` switch, `_ring` (audioplayers), `_lock`/`_wipe`/`_photo` stubs.
- `flutter_app/lib/services/api.dart` — `ack({…, String? imageBase64})` writes `body['image']`; `poll(String uid)`.
- `flutter_app/lib/services/background_service.dart` — `_pollCommands` → `CommandHandler.execute`; `onServiceStart`.
- `flutter_app/lib/main.dart` — `_copyAlarmAsset` sets `alarm_path` (RING support; out of scope but confirms RING fix landed).
- `flutter_app/lib/config.dart` — endpoints (`apiAck` only; no photo-upload endpoint).
- `flutter_app/lib/screens/setup_screen.dart` — registration; never requests Device Admin.
- `flutter_app/pubspec.yaml` — `camera: ^0.10.5+9` present; no `permission_handler`.
- `flutter_app/android/app/src/main/AndroidManifest.xml` — CAMERA permission; `TraceAdminReceiver` (Device Admin); `device_admin` meta-data.
- `flutter_app/android/.../kotlin/com/traceit/app/MainActivity.kt` — `traceit/admin` channel: `requestAdmin`/`isAdmin`/`lockNow`/`wipeData`/`ring`.
- `flutter_app/android/.../kotlin/com/traceit/app/TraceAdminReceiver.kt` — empty `DeviceAdminReceiver` subclass.
- `flutter_app/android/app/src/main/res/xml/device_admin.xml` — `force-lock`, `wipe-data`, etc.
- `api/ack.php` — updates `commands`, saves `uploads/photo_$cid.jpg` from base64 `image`.
- `api/photo_result.php` — read-only; returns `uploads/photo_$cid.jpg` URL when PHOTO is `done`.
- `api/command.php` — poll + 90s `sent` lease re-delivery.
- `api/send_command.php` — `LOCK/RING/PHOTO/WIPE` allowed; PIN check; inserts command.
- `dashboard.php` + `assets/app.js` — action buttons, `pollForPhoto`, photo panel.
- `config.php` / `db.php` — MySQL (`traceit`), XAMPP defaults.
- Prior: `.agents/tasks/investigate-ring-command/report.md` (older state), `.agents/tasks/fix-ring-build/plan.md` (implemented RING fix + stubs; explicitly listed native lock/wipe as out of scope — yet `MainActivity.kt`/Device Admin were added afterward).
