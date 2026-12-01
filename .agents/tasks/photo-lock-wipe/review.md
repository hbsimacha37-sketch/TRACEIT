# PHOTO capture, LOCK/WIPE wiring, Device Admin enrollment, and admin status indicator

This change wires up three previously-stubbed commands (PHOTO, LOCK, WIPE) end-to-end: a Camera2 pipeline in `MainActivity.kt` that captures a JPEG and returns it as bare Base64 over a MethodChannel, Dart-side handlers in `command_handler.dart` that check camera permission and prepend the `data:` URI prefix before ACKing the server, and Device Admin lifecycle plumbing in both `setup_screen.dart` (enrollment on first registration) and `home_screen.dart` (status chip with re-enrollment tap target). `permission_handler: ^11.3.1` and `camera: ^0.10.5+9` are both present in `pubspec.yaml`. Build evidence in `verify.md` records `flutter analyze` → "No issues found" and `flutter build apk --debug` → exit 0, ~201 MB APK.

**Watch for:** `onCaptureCompleted` posts a 500 ms deferred `cleanup()` with no `resultSent` guard — if the image listener fires just before the timer, cleanup closes the `ImageReader` while the listener's `finally` block is still holding the image (likely, low severity). The `requestAdmin` call in `setup_screen.dart` fires after `Navigator.pushReplacement` with a bare `catch (_) {}` — enrollment failures in development are invisible; the user must notice the orange chip on the home screen (confirmed).

**Verdict**: APPROVED

---

## High-level view

The Camera2 pipeline in `MainActivity.kt` checks `CAMERA` permission at entry, prefers the front camera with a fallback to index 0, and runs all camera callbacks on a background `HandlerThread`. All three resource handles (session, device, ImageReader) close through a `cleanup()` helper wired into every error path. A 10-second timeout fires `result.success("error")` if the image listener stalls. The only structural gap is in the happy path: `onCaptureCompleted` defers `cleanup()` by 500 ms without checking `resultSent`, creating a narrow race where the deferred close can run while the image listener is still finishing its buffer copy.

The `requestAdmin` call in `setup_screen.dart` fires after `Navigator.pushReplacement` with a 300 ms delay — the correct order to avoid Android 12+ dialog auto-dismissal. It is wrapped in `try/catch(_) {}`, so any failure is silently swallowed. This is the intended design; the home screen chip is the fallback enrollment path. The practical risk is that enrollment failures leave no trace in development logs.

No prohibited files were modified: `TraceAdminReceiver.kt` contains only the original `DeviceAdminReceiver` stub, and no PHP files appear in the changed set.

---

<details>
<summary>Issues (2)</summary>

1. **Cleanup/image-listener race** — `onCaptureCompleted` posts `cleanup(session, camera)` with a 500 ms delay but does not check `resultSent` inside the delayed block. If the image listener fires and acquires the image just before the 500 ms fires, `imageReader.close()` runs while the listener's `finally` block still holds the image. On most Camera2 implementations this is a no-op, but on some it logs a native error or throws. Fix: add `if (resultSent) return@postDelayed` at the start of the delayed cleanup lambda. The 10-second timeout already has this guard. Confidence: **likely**.

2. **Silent enrollment failure in setup_screen.dart** — The `catch (_) {}` around `requestAdmin` discards exceptions with no log entry. In production this is acceptable since the home screen chip is the fallback, but during development a failure (e.g., FlutterJNI detached during hot-restart) is completely silent. Add `debugPrint` inside the catch to make it diagnosable without changing production behaviour. Confidence: **confirmed**.

</details>

---

<details>
<summary>Details</summary>

## Camera2 cleanup ordering in the happy path

`onCaptureCompleted` posts a delayed `cleanup(session, camera)` to `mainLooper` with a 500 ms grace period. The image listener runs on `cameraHandler` (a background `HandlerThread`), so the two closures run on different threads.

The race: the image listener fires, sets `resultSent = true`, acquires the image via `acquireLatestImage()`, begins copying bytes from `image.planes[0].buffer` — then the 500 ms timer fires on the main thread and calls `imageReader.close()`. The listener's `image?.close()` in `finally` then closes a buffer belonging to an already-released reader. The `resultSent` guard at the top of the image listener prevents a double `result.success` call, but the deferred cleanup block has no equivalent guard. The 10-second timeout block correctly checks `!resultSent` before calling `cleanup()`, so the timeout path does not have this problem.

## Silent enrollment in setup_screen.dart

```dart
await Future.delayed(const Duration(milliseconds: 300));
try {
  await const MethodChannel('traceit/admin').invokeMethod('requestAdmin');
} catch (_) {}
```

The `MethodChannel` call is not widget-lifecycle-sensitive, so it works in production even though the `SetupScreen` widget is off the tree. The concern is purely operational: `catch (_) {}` discards the exception type, message, and stack trace. During development, if the channel call fails for any reason, there is nothing in the logs. A single `debugPrint('requestAdmin failed: $_')` inside the catch would surface it.

## home_screen.dart admin chip refresh timing

`_requestAdmin()` calls `_load()` immediately after the `requestAdmin` channel call returns, without the 500 ms delay the plan specified. `requestAdmin` returns `true` as soon as the Device Admin intent is fired — before the user has interacted with the system dialog. So `_load()` will re-query `isAdmin` before the user has had a chance to tap "Activate", and the chip will show inactive until the next manual refresh. This is cosmetically imperfect but not a functional problem: the chip updates correctly on the next `_load()` call (pull-to-refresh, re-open app, or the refresh button).

</details>

---

<details>
<summary>File map</summary>

| File | What changed |
|---|---|
| `flutter_app/android/app/src/main/kotlin/com/traceit/app/MainActivity.kt` | Added `capturePhoto` Camera2 pipeline: permission guard, front-camera selection, HandlerThread, ImageReader, `cleanup()` helper, 10-second timeout, `resultSent` guard |
| `flutter_app/lib/services/command_handler.dart` | Replaced `_photo`, `_lock`, `_wipe` stubs with real MethodChannel calls; added `permission_handler` and `flutter/services.dart` imports |
| `flutter_app/lib/screens/setup_screen.dart` | Added `requestAdmin` invocation after navigation with 300 ms delay; `flutter/services.dart` already imported |
| `flutter_app/lib/screens/home_screen.dart` | Added `_adminActive` field, `isAdmin` query in `_load()`, `_requestAdmin()` method, tappable admin-status chip |
| `flutter_app/pubspec.yaml` | Added `permission_handler: ^11.3.1`; `camera: ^0.10.5+9` retained |

Full diff: `git diff main -- flutter_app/android flutter_app/lib flutter_app/pubspec.yaml`

</details>
