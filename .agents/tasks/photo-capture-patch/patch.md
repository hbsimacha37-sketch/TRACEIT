# Photo Capture Patch — End-to-End Camera to Upload

## Decision: Fallback path taken

`flutter_background_service_android` version **6.3.1** was installed (locked in `pubspec.lock`).
Inspecting `BackgroundService.java` from the pub cache confirmed that `setPluginRegistrantCallback`
does **not** exist in this version. The primary path (registering `BackgroundCameraPlugin` on the
background engine via a callback) is therefore unavailable.

**Fallback path chosen:** Remove the `probeLiveness` gate from `_photo()` and relay directly
through the existing main-isolate `takePhoto` / `photoResult` event pair.

---

## Root cause of the original failure

`CommandHandler._photo()` sent a `probeLiveness` event and waited up to 3 seconds for the main
isolate to reply. When the app was backgrounded far enough that Android had killed the UI process,
or the Flutter engine was simply suspended, the probe timed out. The method then returned:

```
photo failed: app must be open in foreground to take photo
```

No photo was ever attempted.

---

## Files changed

### 1. `flutter_app/lib/services/command_handler.dart`

**Before:** `_photo()` sent `probeLiveness`, waited 3 s for `probeLivenessResult`, and returned an
error if no response came. Only after a positive probe did it issue `takePhoto`.

**After:** `_photo()` skips the liveness probe entirely. It immediately subscribes to `photoResult`
and invokes `takePhoto`. The 30-second timeout on the result subscription is preserved.

```dart
// REMOVED — the entire probeLiveness block:
//   probeCompleter, probeSub, service.invoke('probeLiveness'), ...
//   if (!mainIsolateAlive) { ... return; }

// KEPT — direct relay:
final resultFuture = service
    .on('photoResult')
    .firstWhere((data) => data != null && data['command_id'] == id)
    .timeout(const Duration(seconds: 30));
service.invoke('takePhoto', {'command_id': id});
```

### 2. `flutter_app/lib/main.dart`

**Before:** `_registerMainIsolateHandlers()` registered a `probeLiveness` listener that echoed
back `probeLivenessResult`.

**After:** That listener is removed — it is no longer needed.

### 3. `flutter_app/android/app/src/main/kotlin/com/traceit/app/BackgroundCameraPlugin.kt` *(new)*

A self-contained Camera2 capture object that registers a `MethodChannel` on `traceit/camera`.
Created as specified. Not called from the background service in this fallback path, but registered
on the foreground engine so the channel is available if needed.

### 4. `flutter_app/android/app/src/main/kotlin/com/traceit/app/MainActivity.kt`

**After `super.configureFlutterEngine(flutterEngine)` added:**

```kotlin
BackgroundCameraPlugin.register(flutterEngine.dartExecutor.binaryMessenger, applicationContext)
```

This registers the `traceit/camera` channel on the foreground engine.

---

## Working photo flow (after patch)

```
Server issues PHOTO command
        │
        ▼
BackgroundService (flutter_background_service) polls /poll endpoint
        │
        ▼
CommandHandler._photo() — background isolate
  1. Checks camera permission (read-only, no dialog)
  2. Subscribes to service.on('photoResult') with 30 s timeout
  3. Calls service.invoke('takePhoto', {'command_id': id})
        │
        ▼ (IPC via flutter_background_service Pipe)
main.dart _registerMainIsolateHandlers() — main isolate
  Receives 'takePhoto' event
  Calls MethodChannel('traceit/admin').invokeMethod('capturePhoto')
        │
        ▼
MainActivity.kt capturePhoto handler (Camera2)
  Opens front camera → captures JPEG → Base64 encodes
  Returns b64 string to Dart
        │
        ▼
main.dart sends service.invoke('photoResult', {'command_id': id, 'b64': b64})
        │
        ▼
CommandHandler._photo() receives photoResult
  Calls Api.ack(ok: true, imageBase64: 'data:image/jpeg;base64,<b64>')
        │
        ▼
Server receives image, marks command done
```

---

## Foreground constraints

The relay still depends on the main Flutter isolate being alive. If Android has killed the app
process entirely (not just backgrounded it), the `takePhoto` event will never be handled and the
30-second timeout will fire with `photo failed: TimeoutException`. To capture photos with zero
foreground dependency would require `setPluginRegistrantCallback` (not available until a later
version of `flutter_background_service_android`) or a native Android `Service` subclass.

The practical improvement: the app process survives in the background as a foreground service
(`FOREGROUND_SERVICE_CAMERA` permission declared). Android keeps the process alive as long as the
notification is visible. The old code failed even in this case because the liveness probe returned
false — the probe had a 3-second timeout that proved too short. The new code eliminates the probe
entirely and uses the full 30-second relay window.

---

## Build result

`flutter build apk --release` — **succeeded**
Output: `build\app\outputs\flutter-apk\app-release.apk` (51.6 MB)
Warnings: 2 pre-existing lint warnings (unused import, unnecessary import) — no errors.
