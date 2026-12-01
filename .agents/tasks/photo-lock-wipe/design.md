# Technical Design — PHOTO capture + LOCK/WIPE wiring (TRACEIT Flutter/Android)

## Overview

This design implements the three remaining command handlers in `command_handler.dart` — `LOCK`, `WIPE`, `PHOTO` — and the Device Admin grant flow that makes lock/wipe actually take effect. Today all three are stubs that ack `ok:false`; the native `traceit/admin` channel in `MainActivity.kt` already implements `lockNow`/`wipeData`/`isAdmin`/`requestAdmin`, but no Dart ever calls it and Device Admin is never granted.

A single architectural fact drives every decision below and is verified against the plugin source: **the `flutter_background_service` isolate runs inside its own `FlutterEngine`, not the main app's engine.** In `BackgroundService.runService()` the plugin does `backgroundEngine = new FlutterEngine(this)` (auto-registers all plugins, then explicitly *removes* the UI plugin) and registers only its own internal control channel `id.flutter/background_service_android_bg`. The `traceit/admin` handler is set up in `MainActivity.configureFlutterEngine`, which runs only for the **main** engine. Therefore a `MethodChannel('traceit/admin').invokeMethod('lockNow')` call made from the background isolate (where `_lock`/`_wipe`/`_photo` actually execute) targets the background engine's binary messenger, which has no handler, and throws `MissingPluginException`. The brief's suggested wiring (decision #2: "call `MethodChannel('traceit/admin').invokeMethod('lockNow'/'wipeData')`") is based on the unstated assumption that the channel is reachable from the background isolate — it is not. This design corrects that.

**Technology stack (locked once approved):** Flutter 3.x (Dart `>=3.0.0`), Android Kotlin (JVM 17, `compileSdk=36`, `targetSdk=28`, `minSdk=flutter.minSdkVersion` ≈ 21), Camera2 (`android.hardware.camera2`, available API 21+), DevicePolicyManager (Device Admin). No new external packages. The `camera` pubspec entry stays but is unused by the new code (see PHOTO decision). One **local** path plugin is added to pubspec to solve the engine-isolation problem — this is the only pubspec change and is genuinely needed.

---

## 1. PHOTO capture approach — decision and justification

**Chosen: option (b), native Camera2 capture via a `capturePhoto` method — but registered on the *background* engine, not in `MainActivity.kt`.**

Reasoning, citing what the code showed:

- `command_handler._photo` runs in the `flutter_background_service` isolate, confirmed by `background_service.dart` (`_pollCommands` → `CommandHandler.execute`, running under `onServiceStart` in the service isolate). This is the same path `_ring` uses.
- **Option (c) — `CameraController` directly in the background isolate** is rejected. `camera_android` (`CameraPlugin`) *is* auto-registered on the background engine (it appears in `GeneratedPluginRegistrant.registerWith`, which runs for every engine). But `CameraController` drives a Flutter `SurfaceTexture` and is built for the foreground render pipeline; from a background/service isolate with no `FlutterView` surface it historically fails to initialize or produces no frames, and the failure is silent (indistinguishable from today's stub). For an anti-theft "find my phone" photo the phone is screen-off/backgrounded — exactly the state where the texture path breaks.
- **Option (a) — forward `PHOTO` to the main isolate via `FlutterBackgroundService().invoke('photo', {...})` and capture there** is rejected on two counts. First, the main isolate's `CameraController` still needs the foreground `FlutterView` surface, so it only works while the app is *visible*, not screen-off. Second, the main isolate (and `MainActivity`'s engine) is alive only while the app is backgrounded-but-not-swiped and has not been rebooted; once the user swipes the app away or the device reboots (the `BootReceiver` restarts only the service, not the UI), the main isolate is gone, so `invoke('photo')` would have no listener. A background capture must not depend on the UI being alive.
- **Option (b) — native Camera2 (`CameraManager.openCamera` + `ImageReader`) on the service/background engine** is the only path that needs no Flutter texture and no main isolate, so it works screen-off and when the app has been swiped away. This is the investigation's recommendation and the code confirms it is feasible: Camera2 is available from API 21 (`minSdk` ≥ 21), the foreground service keeps the process alive, and `targetSdk=28` means the app is exempt from the Android-14 foreground-service-type camera requirement (see §6). The cost is more Kotlin, addressed below.

The capture returns JPEG bytes as base64 to Dart, which attaches them to the ack exactly as the existing `Api.ack(imageBase64: …)` / `ack.php` pipeline expects (base64 in the `image` field → `uploads/photo_$cid.jpg`). No server changes.

**Where the handler lives — the engine-isolation fix.** Putting `capturePhoto` in `MainActivity.kt`'s `traceit/admin` channel (as the brief's option (b) literally says) would still make it unreachable from the background isolate, for the reason in the Overview. The only clean, supported way to register a MethodChannel handler that is reachable from the background isolate is to make it a **Flutter plugin** so that `GeneratedPluginRegistrant` auto-registers it on every engine — including the background engine the plugin spins up. Verified: `BackgroundService` creates the engine with `automaticallyRegisterPlugins` defaulting on (the existing comment in `background_service.dart` confirms geolocator/battery_plus/shared_preferences/audioplayers "are registered automatically by the FlutterEngine that flutter_background_service_android creates"), and `GeneratedPluginRegistrant.registerWith` is what runs. A plugin declared in `pubspec.yaml` (even a local `path:` one) is added to that generated registrant on `flutter pub get`. Subclassing the plugin's `BackgroundService` is *not* viable — `FlutterBackgroundServicePlugin.start()` and `BootReceiver` both hardcode `new Intent(context, BackgroundService.class)`, so a subclass would no longer be started by the plugin or restarted on boot, and `isServiceRunning()` (which checks `BackgroundService.class.getName()`) would break.

Therefore: introduce a small **local plugin `traceit_admin`** (our own code, a `path:` dependency — not an external package) whose Android side registers a `traceit/admin_bg` MethodChannel implementing `lockNow`, `wipeData`, and `capturePhoto`. It auto-registers on both engines; the background isolate calls it and the call lands on the background engine's handler. `MainActivity.kt`'s existing `traceit/admin` channel stays for the foreground-only UI methods (`requestAdmin`, `isAdmin`, and the new `requestCameraPermission`) which need the main engine / an Activity context.

Channel naming: the background-reachable channel is `traceit/admin_bg` (distinct from `traceit/admin` in `MainActivity`) to avoid any same-name/duplicate-registration ordering ambiguity between engines. The background isolate (`_lock`/`_wipe`/`_photo`) only ever calls `traceit/admin_bg`; the UI (`setup_screen`/`home_screen`) only ever calls `traceit/admin`.

---

## 2. LOCK / WIPE wiring (exact Dart + error handling)

Both handlers call `traceit/admin_bg` (the background-reachable plugin channel), not `traceit/admin`. The native methods already mirror the existing `MainActivity` logic (admin-active check → `lockNow()` / `wipeData(0)`), implemented in the plugin with the application context (see §5).

`_lock`:
```dart
static Future<void> _lock(int id) async {
  try {
    final ok = await MethodChannel('traceit/admin_bg')
        .invokeMethod<bool>('lockNow') ?? false;
    if (ok) {
      await Api.ack(id: id, ok: true, result: 'locked');
    } else {
      await Api.ack(id: id, ok: false, result: 'device admin not active');
    }
  } catch (e) {
    await Api.ack(id: id, ok: false, result: 'lock failed: $e');
  }
}
```

`_wipe` — same shape, plus a timing concern. `dpm.wipeData(0)` factory-resets the device, which would abort the ack HTTP POST if it fired before the POST flushed. So the native `wipeData` (§5) checks admin, returns `true` *immediately*, and schedules the actual `dpm.wipeData(0)` on a 3-second `Handler.postDelayed` to let the ack upload first. This delay is a heuristic, not a guarantee (see §10).
```dart
static Future<void> _wipe(int id) async {
  try {
    final ok = await MethodChannel('traceit/admin_bg')
        .invokeMethod<bool>('wipeData') ?? false;
    if (ok) {
      await Api.ack(id: id, ok: true, result: 'wiped');
    } else {
      await Api.ack(id: id, ok: false, result: 'device admin not active');
    }
  } catch (e) {
    await Api.ack(id: id, ok: false, result: 'wipe failed: $e');
  }
}
```

Error handling, per operation:

| Operation | Failure condition | Recoverable? | Caller receives | Logged where |
|---|---|---|---|---|
| `invokeMethod('lockNow')` | Admin not active (`lockNow` returns `false`) | Recoverable — user grants admin via UI, command re-delivered after 90s lease | `Api.ack(ok:false, 'device admin not active')` | Kotlin `Log.w` in plugin; Dart `result` field |
| `invokeMethod('lockNow')` | `MissingPluginException`/any throw (e.g. plugin not registered, channel error) | Fatal for this attempt, recoverable on retry | `Api.ack(ok:false, 'lock failed: $e')` | Dart try/catch (no logger in project; `result` carries detail) |
| `invokeMethod('wipeData')` returns `false` | Admin not active | Recoverable as above | `Api.ack(ok:false, 'device admin not active')` | Kotlin `Log.w` |
| `invokeMethod('wipeData')` throws | Plugin/channel error | Fatal for this attempt | `Api.ack(ok:false, 'wipe failed: $e')` | Dart try/catch |
| ack POST itself fails (network) | Already swallowed by `Api.ack`'s `catch (_) {}` | Recoverable — `command.php` re-delivers `sent` commands after the 90s lease, so the device re-runs the handler and retries the ack | (no caller; fire-and-forget) | None (existing behavior) |

Invariant: a `LOCK`/`WIPE` command from the dashboard always produces exactly one ack per delivery attempt (success, admin-not-active, or `* failed: $e`). The `execute` switch's existing catch-all (`handler error: $e`) already guarantees an ack even if a handler throws uncaught; the per-handler try/catch above makes the failure reason specific. The command-idempotency invariant is owned by the server (`ack.php` keys the photo by `command_id`; `command.php`'s lease makes re-delivery safe). Duplicate captures after re-delivery overwrite `uploads/photo_$cid.jpg` — harmless.

---

## 3. PHOTO capture — Kotlin implementation (plugin) and Dart wiring

### 3a. Dart `_photo`
```dart
static Future<void> _photo(int id) async {
  try {
    final res = await MethodChannel('traceit/admin_bg')
        .invokeMethod<Map>('capturePhoto');
    if (res != null && res['ok'] == true) {
      final b64 = (res['image'] as String?) ?? '';
      // ack.php's regex strips the data: URI prefix before base64-decoding.
      await Api.ack(
        id: id,
        ok: true,
        result: 'photo captured',
        imageBase64: 'data:image/jpeg;base64,$b64',
      );
    } else {
      await Api.ack(
        id: id,
        ok: false,
        result: 'photo failed: ${res?['error'] ?? 'unknown'}',
      );
    }
  } catch (e) {
    await Api.ack(id: id, ok: false, result: 'photo failed: $e');
  }
}
```
Validation of the plugin return value (external input to Dart): `res` may be `null` or a `Map`; `res['ok']` is treated truthy only when `== true`; `res['image']` is required and non-empty on success — if empty, fall through to the `ok:false` branch with `'photo failed: image empty'` (add an explicit empty check before building the data URI). On any throw (incl. `MissingPluginException` if the plugin somehow isn't registered), ack `ok:false, 'photo failed: $e'`. This guarantees the dashboard never hangs in `pending` for ~2 min as it does today — it gets a definite `done` (with image) or `failed`.

### 3b. Kotlin `capturePhoto` (in `TraceitAdminPlugin`)
Runs on the background engine with the **application context**. Camera2 is asynchronous and must not block the platform (main) thread, so the work happens on a `HandlerThread`; `MethodChannel.Result` is thread-safe and is called exactly once (guarded by an `AtomicBoolean`).

Flow:
1. Permission check: `ContextCompat.checkSelfPermission(context, CAMERA) != GRANTED` → `result.success(mapOf("ok" to false, "error" to "camera permission not granted"))`. (The UI grants this during setup — §4.)
2. Acquire `CameraManager`; find a camera id preferring `LENS_FACING_FRONT`, else the first available.
3. Start a `HandlerThread("traceit-cam")`; open the camera on its `Handler`.
4. On `onOpened`: create an `ImageReader` of format `JPEG`, size = smallest available JPEG stream size with `width <= 640` (query `SCALER_STREAM_CONFIGURATION_MAP`); create a `CaptureRequest` from `TEMPLATE_STILL_CAPTURE`, target the `ImageReader` surface, set `JPEG_ORIENTATION` to the chosen camera's `SENSOR_ORIENTATION`, set `JPEG_QUALITY` to 70; open a `CameraCaptureSession` and call `capture(...)`.
5. On `ImageReader.onImageAvailable`: acquire the latest image, read its `ByteBuffer` (JPEG plane), `Base64.encodeToString(bytes, NO_WRAP)`, close the image, release camera + reader + quit the thread; `result.success(mapOf("ok" to true, "image" to b64))`.
6. On `onError`/`onDisconnected`: release, `result.success(mapOf("ok" to false, "error" to "camera open failed: <reason>"))`.
7. Timeout: a 10s `Handler.postDelayed` guard; if no result yet, release everything and `result.success(mapOf("ok" to false, "error" to "capture timeout"))`.
8. Reentrancy: an `AtomicBoolean busy` guards against concurrent `capturePhoto` calls (a phone has one camera); a second call while busy returns `ok:false, "camera busy"`.

Edge cases:
- **No front camera** (some tablets): fall back to the first camera (back). The "find my phone" photo is best-effort.
- **Camera in use by another app**: `onError(ERROR_MAX_CAMERAS_IN_USE / BUSY)` → `ok:false, "camera busy"`. Recoverable by retry (command re-delivery).
- **JPEG not supported on the front camera** (rare): fall back to `YUV_420_888` and convert via `YuvImage` → JPEG. Flagged in §10 for on-device testing; most modern phones support JPEG still capture on the front camera, so JPEG is the default path.
- **Orientation**: front-camera JPEG orientation in a screen-off/background capture cannot reliably read the display rotation; setting `JPEG_ORIENTATION = SENSOR_ORIENTATION` gives an upright-enough image for recovery. Acceptable for this use case.
- **Payload size**: smallest-JPEG-≤640px at quality 70 ≈ 30–60 KB → base64 ≈ 40–80 KB, well within the 20s ack timeout even on slow links.

`lockNow` and `wipeData` in the same plugin use the application context and `ComponentName(context, TraceAdminReceiver::class.java)`:
```kotlin
"lockNow" -> {
  val dpm = ctx.getSystemService(DEVICE_POLICY_SERVICE) as DevicePolicyManager
  val comp = ComponentName(ctx, TraceAdminReceiver::class.java)
  result.success(if (dpm.isAdminActive(comp)) { dpm.lockNow(); true } else false)
}
"wipeData" -> {
  val dpm = ctx.getSystemService(DEVICE_POLICY_SERVICE) as DevicePolicyManager
  val comp = ComponentName(ctx, TraceAdminReceiver::class.java)
  if (dpm.isAdminActive(comp)) {
    result.success(true)
    Handler(Looper.getMainLooper()).postDelayed({ dpm.wipeData(0) }, 3000) // let ack flush
  } else result.success(false)
}
```
`lockNow()` is non-destructive (device locks, process continues) — no timing concern. `wipeData` matches the existing `MainActivity` call (`wipeData(0)`, device-only; `device_admin.xml` already declares `wipe-data`).

---

## 4. Device Admin grant flow UX + `isAdmin` surfacing

`requestAdmin` launches `ACTION_ADD_DEVICE_ADMIN` — a system **Activity** — so it must run on the main/UI isolate via `MainActivity`'s `traceit/admin` channel (the main engine has the Activity context). It is fire-and-forget on the Dart side: `invokeMethod('requestAdmin')` returns `true` after `startActivity(...)`; the user then accepts or cancels the system dialog.

**Placement decision (one primary, one secondary):**
- **Primary — auto-prompt at the end of setup registration.** In `setup_screen.dart _register()`, after `Storage.setRegistered(true)` succeeds and before the background-service restart / navigation to `HomeScreen`, call `MethodChannel('traceit/admin').invokeMethod('requestAdmin')` (wrapped in try/catch so a failure never breaks registration). Justification: an anti-theft app's lock/wipe are useless without Device Admin, so onboarding is the moment the user is most willing to grant it and the device is least likely to already be lost. Auto-prompting maximizes grant rate before the device is ever at risk.
- **Secondary — status + re-enable on the HomeScreen.** Add a "Device Protection" row in the HomeScreen status card: pull `isAdmin` via `MethodChannel('traceit/admin').invokeMethod<bool>('isAdmin')` in `_load()`; show **Active** (green) or **Not active** (red). When not active, the row is tappable and calls `requestAdmin` again. This covers: the user cancels the onboarding dialog, later revokes admin, reinstalls the app, or the device reboots (after a reboot the `BootReceiver` restarts only the service, not the UI, so the user re-opening the app sees the status and can re-enable).

Justification of placement vs. the alternatives: putting it *only* on the HomeScreen (no auto-prompt) risks users never granting it; putting it *only* at setup gives no recovery path after revoke/reinstall. Primary-at-setup + secondary-on-HomeScreen is the minimal pair that covers both.

`isAdmin` is the only status surfaced (camera-permission status is also shown optionally — see §5). The HomeScreen refresh button (already present) re-pulls `isAdmin`.

---

## 5. CAMERA permission handling

`AndroidManifest.xml` already declares `android.permission.CAMERA`. With `targetSdk=28`, CAMERA is a dangerous permission and must be requested at runtime. Because the native `capturePhoto` runs from the background service (no UI to prompt), the permission **must be granted during onboarding, before the phone is ever lost**.

**Decision: request CAMERA natively via the existing `MainActivity` channel — do NOT add `permission_handler`.** Justification: the request is a one-time setup action, the existing `traceit/admin` channel already lives in `MainActivity` (which has the Activity context `ActivityCompat.requestPermissions` needs), and `onRequestPermissionsResult` is trivially available on the `FlutterActivity`. Adding `permission_handler` would be a new external package for a single one-shot prompt; the native path keeps all admin/camera/permission native logic on the native side, consistent with how `requestAdmin` is already done.

New `requestCameraPermission` method in `MainActivity.kt` (`traceit/admin` channel):
```kotlin
"requestCameraPermission" -> {
  if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) == GRANTED) {
    result.success(true); return@setMethodCallHandler
  }
  pendingCameraResult = result            // MethodChannel.Result field
  ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.CAMERA), REQ_CAMERA)
}
```
plus override `onRequestPermissionsResult`:
```kotlin
override fun onRequestPermissionsResult(rc: Int, perms: Array<String>, grant: IntArray) {
  super.onRequestPermissionsResult(rc, perms, grant)
  if (rc == REQ_CAMERA) {
    val granted = grant.isNotEmpty() && grant[0] == PackageManager.PERMISSION_GRANTED
    pendingCameraResult?.success(granted); pendingCameraResult = null
  }
}
```
Notes: do not call `result.success` synchronously when actually requesting (the result arrives in `onRequestPermissionsResult`); only the already-granted fast path returns synchronously. Keep a single `pendingCameraResult` field (requests are serialized from the UI).

**Call site (setup):** in `setup_screen.dart _register()`, right after `setRegistered(true)` and before `requestAdmin`, call `await MethodChannel('traceit/admin').invokeMethod<bool>('requestCameraPermission')`. If `false`, show a non-blocking warning ("Camera permission denied — photo capture won't work") but still proceed (registration and admin grant are independent). The HomeScreen status card optionally shows "Camera: granted/denied" (pulled via a new `hasCameraPermission` method, or inferred by re-invoking `requestCameraPermission` which no-ops if already granted).

**Native `capturePhoto` does not request permission itself** (it can't prompt from the background); it returns `ok:false, "camera permission not granted"` if the permission is missing, which the dashboard surfaces as a clear failure and the user can fix by re-opening the app and granting via the HomeScreen re-prompt.

### Foreground service type
The existing foreground service type is `location|dataSync` (manifest + `AndroidConfiguration.foregroundServiceTypes`). **This design does not change it.** Reasoning: `targetSdk=28` exempts the app from the Android-14 requirement that a `camera`-type foreground service be started to use the camera in the background, and the Android-9 background-camera restriction exempts any app that has *a* foreground service running. Changing the type to add `camera` risks `startForeground` failing if CAMERA permission isn't granted at service-start time, which would regress the core tracking service. **Fallback (if on-device testing shows background camera blocked on a specific Android version):** add `AndroidForegroundType.camera` to both the manifest `foregroundServiceType` and the Dart `foregroundServiceTypes` list (the enum supports `camera`), after ensuring the CAMERA permission is granted *before* the service starts. This is a documented fallback, not the default.

---

## 6. Files to change (one-line each)

New files (local plugin `traceit_admin`):
- `flutter_app/plugins/traceit_admin/pubspec.yaml` — declares a Flutter plugin with android platform `com.traceit.admin` / `TraceitAdminPlugin`.
- `flutter_app/plugins/traceit_admin/android/build.gradle.kts` — Android library, `compileSdk=36`, `minSdk=21`, JVM 17, `androidx.core:core-ktx` dep.
- `flutter_app/plugins/traceit_admin/android/src/main/AndroidManifest.xml` — minimal (namespace only).
- `flutter_app/plugins/traceit_admin/android/src/main/kotlin/com/traceit/admin/TraceitAdminPlugin.kt` — `FlutterPlugin`; on attach registers `traceit/admin_bg` with `lockNow`, `wipeData`, `capturePhoto` (Camera2/ImageReader); on detach clears handler.

Modified files:
- `flutter_app/pubspec.yaml` — add `traceit_admin: path: plugins/traceit_admin` under `dependencies` (the only pubspec change; triggers `GeneratedPluginRegistrant` to register the plugin on every engine). No `permission_handler`.
- `flutter_app/lib/services/command_handler.dart` — replace `_lock`, `_wipe`, `_photo` stubs with the wired versions in §2 and §3a; add `import 'package:flutter/services.dart';` (for `MethodChannel`).
- `flutter_app/lib/screens/setup_screen.dart` — after `setRegistered(true)`, request CAMERA permission then Device Admin via `MethodChannel('traceit/admin')` (wrapped in try/catch, non-blocking).
- `flutter_app/lib/screens/home_screen.dart` — add a "Device Protection" status row pulling `isAdmin` from `traceit/admin`; tappable to call `requestAdmin` when inactive; refresh in `_load()`; optionally show camera-permission status.
- `flutter_app/android/app/src/main/kotlin/com/traceit/app/MainActivity.kt` — add `requestCameraPermission` handler + `onRequestPermissionsResult` + a `pendingCameraResult` field and `REQ_CAMERA` constant; keep existing `requestAdmin`/`isAdmin` (the existing `lockNow`/`wipeData`/`ring` become dead code — superseded by the background plugin; removing them is optional cleanup, not required).

Unchanged (confirmed): `api.dart`, `background_service.dart`, `config.dart`, `storage.dart`, `main.dart`, `AndroidManifest.xml` (permissions/receiver/service already correct), `device_admin.xml`, all PHP server files, `dashboard.php`, `app.js`.

---

## 7. Integration points & APIs

- Dart → native (background engine): `MethodChannel('traceit/admin_bg')` — `lockNow()→bool`, `wipeData()→bool`, `capturePhoto()→{ok:bool, image?:String, error?:String}`.
- Dart → native (main engine, UI): `MethodChannel('traceit/admin')` — `requestAdmin()→bool` (existing), `isAdmin()→bool` (existing), `requestCameraPermission()→bool` (new).
- Dart → server: `Api.ack(id, ok, result, imageBase64)` — already supports `image`; for PHOTO pass `imageBase64: 'data:image/jpeg;base64,$b64'`. `ack.php` strips the prefix and writes `uploads/photo_$cid.jpg`; `photo_result.php` + `app.js` already poll and display it (server complete, unchanged).
- The `execute` switch and its catch-all (`handler error: $e`) are unchanged and remain the last line of defense.

---

## 8. Validation rules / invariants

- `command_id` is trusted (server-issued); handlers do not validate it.
- `capturePhoto` return: `ok` truthy only if `==true`; `image` required and non-empty on success (Dart explicit-empty-check); on `ok:false`, `error` is a short string surfaced in `result`.
- Device Admin active is the precondition for `lockNow`/`wipeData` doing anything; ownership: the native method checks `dpm.isAdminActive(comp)` and returns `false` (not throw) when inactive — Dart maps `false`→`'device admin not active'`. The grant (making it active) is a UI action owned by the setup/HomeScreen flow; the background handler never grants.
- CAMERA permission is a precondition for `capturePhoto`; ownership: granted by the UI (`requestCameraPermission` at setup / re-prompt on HomeScreen), enforced (checked) by the native `capturePhoto`. On missing permission, `capturePhoto` returns `ok:false` (not a crash); the background handler never requests.
- One ack per delivery attempt: owned by `command_handler` (each branch calls `Api.ack` exactly once) plus the `execute` catch-all. Idempotent re-delivery owned by server (`command.php` 90s lease; `ack.php` overwrites `photo_$cid.jpg`).

---

## 9. Testability

- **Unit-testable (Dart, no device):** `_lock`/`_wipe`/`_photo` decision logic by mocking `MethodChannel` and `Api` — verify the ack `(ok, result)` for each branch (true/false/throw). The plugin return-value parsing in `_photo` (null map, `ok:false`, empty image, throw) is pure logic.
- **Integration/manual (device required):** Camera2 capture, Device Admin grant dialog, `lockNow`/`wipeData` against a real `DevicePolicyManager`, and background/screen-off behavior cannot be meaningfully unit-tested and must be verified on-device (§10). The foreground/background distinction, the engine-isolation behavior, and the `MissingPluginException`-vs-not behavior are exactly what the manual checklist validates.

---

## 10. Known limitations & on-device test checklist

Known limitations:
- Background capture depends on the foreground service keeping the app out of Android's "background" camera restriction; `targetSdk=28` exempts the app from the API-34 `camera`-FGS-type requirement, but device/OEM behavior varies — see checklist item 5 and the §5 fallback.
- `wipeData` ack-then-wipe uses a 3s heuristic delay; on a very slow/unstable network the ack could be lost (command re-delivered after 90s, but the device is already wiped so re-delivery acks nothing). The 3s is a pragmatic choice, not guaranteed.
- Front-camera JPEG orientation in a screen-off capture is best-effort (no reliable display rotation); acceptable for recovery.
- The `camera` package remains an unused dependency (dead weight) — leaving it avoids an extra pubspec churn; removing it is optional cleanup.
- `MainActivity`'s `lockNow`/`wipeData`/`ring` handlers become dead code; not removed to keep the change focused.

On-device test checklist (the user must verify, since camera-in-background and Device Admin cannot be simulated):
1. **Build:** `flutter pub get` regenerates `GeneratedPluginRegistrant` including `TraceitAdminPlugin`; app builds and installs.
2. **Admin grant at setup:** register a device → system "Activate device admin" dialog appears → accept → HomeScreen shows "Device Protection: Active". Cancel instead → shows "Not active", tap to re-enable.
3. **LOCK (foreground):** send LOCK from dashboard while app open → device locks, dashboard shows `locked`.
4. **LOCK (screen off):** lock the phone, screen off, wait 60s (poll), send LOCK → device locks, dashboard `locked`.
5. **LOCK (app swiped away):** swipe app from recents (service still running), send LOCK → device locks. If this fails, the app is hitting a background-camera/restrictions quirk — re-check the §5 foreground-service-type fallback. (LOCK itself needs only DevicePolicyManager, not camera, so it should pass.)
6. **PHOTO (screen off):** send PHOTO with screen off → `uploads/photo_<id>.jpg` appears, dashboard panel shows the front-camera image within ~2 min.
7. **PHOTO permission denied:** deny CAMERA at setup, send PHOTO → dashboard shows `photo failed: camera permission not granted` (not a 2-min hang). Re-open app, grant via HomeScreen, retry → works.
8. **PHOTO camera busy:** open another camera app, send PHOTO → `photo failed: camera busy` (or `camera open failed`); retry after closing → works.
9. **WIPE:** send WIPE with admin active → dashboard shows `wiped` within a few seconds, then the device factory-resets (~3s after ack). Back up the device first.
10. **Admin not active:** disable Device Admin in system settings, send LOCK/WIPE → dashboard shows `device admin not active`.
11. **Reboot:** reboot the device (do not open the app), send LOCK → should still lock (BootReceiver restarted the service). Confirm HomeScreen re-shows "Not active" only if admin was revoked, and re-enable works.

---

## 12. Assumptions

- The original user request behind this workflow ("check if the photo capture is working properly, LOCK and WIPE and where does the captured photo go") is read as "make PHOTO/LOCK/WIPE actually work end-to-end" — the brief confirms this scope.
- `minSdk` resolves to Flutter's default (≥21); Camera2 is therefore available on all supported devices. (If a future build pins `minSdk` below 21, the Camera2 path would need a `camera1` fallback — out of scope.)
- The PHP server is complete and correct (per the investigation) and is not modified.
- This is not a git repo; no git operations are used.
- The brief's suggested `MethodChannel('traceit/admin')` for `lockNow`/`wipeData` from the background isolate is corrected to `traceit/admin_bg` because the background service's engine does not carry `MainActivity`'s handler (verified in plugin source `BackgroundService.java`). This is the single most important divergence from the brief, and it is forced by the code, not a preference.
