# Implementation Plan — PHOTO capture + LOCK/WIPE Device Admin wiring

## Current state (confirmed by code reading)

| File | Current state |
|---|---|
| `command_handler.dart` | `_photo` stubs `ok:false`; `_lock`/`_wipe` stub `ok:false` — no MethodChannel calls |
| `MainActivity.kt` | Has `requestAdmin`, `isAdmin`, `lockNow`, `wipeData`, `ring`. `capturePhoto` **absent**. |
| `pubspec.yaml` | `camera: ^0.10.5+9` present; `permission_handler` **absent** |
| `AndroidManifest.xml` | `CAMERA`, `VIBRATE`, `INTERNET` already declared — no changes needed |
| `setup_screen.dart` | No `flutter/services.dart` import; no `requestAdmin` call after registration |
| `home_screen.dart` | No `flutter/services.dart` import; no admin-status state or chip |
| `TraceAdminReceiver.kt` | Minimal stub — **do not touch** |
| `api.dart` | `ack()` already accepts `imageBase64` and sends it as `"image"` — no changes needed |

---

## Plan

- [ ] 1. Add `permission_handler` to `pubspec.yaml`.
      Add `permission_handler: ^11.3.1` under the `# Camera` comment in `dependencies`.
      Leave `camera: ^0.10.5+9` unchanged.
      Files: `flutter_app/pubspec.yaml`
      Verify: `cd flutter_app && flutter pub get` — exits 0, no dependency-conflict errors.

- [ ] 2. Add `capturePhoto` to `MainActivity.kt`.
      Add these imports at the top of the file (after existing imports):
      `android.graphics.ImageFormat`, `android.hardware.camera2.*`,
      `android.media.Image`, `android.media.ImageReader`,
      `android.os.Handler`, `android.os.HandlerThread`,
      `android.util.Base64`, `androidx.core.content.ContextCompat`,
      `android.content.pm.PackageManager`.

      Insert a `"capturePhoto" ->` branch inside the `when`-block, immediately before
      `else -> result.notImplemented()`. The branch must:
      1. Guard: if CAMERA permission is not granted, call `result.success("permission_denied")` and return.
      2. Get `CameraManager` via `getSystemService(Context.CAMERA_SERVICE) as CameraManager`.
      3. Choose camera ID: iterate `cameraManager.cameraIdList`; prefer the ID whose
         `LENS_FACING` characteristic equals `CameraCharacteristics.LENS_FACING_FRONT`;
         fall back to `cameraIdList[0]` if none found.
      4. Create a `HandlerThread("CameraCapture")`, call `.start()`, obtain its looper,
         create a `Handler` on that looper.
      5. Create `ImageReader.newInstance(640, 480, ImageFormat.JPEG, 1)`.
      6. Call `cameraManager.openCamera(cameraId, object : CameraDevice.StateCallback() { ... }, handler)`.
         In `onOpened`: create a capture session with the ImageReader surface.
         In `onConfigured`: build a `TEMPLATE_STILL_CAPTURE` request and call `capture()`.
         In `onCaptureCompleted` (via `CameraCaptureSession.CaptureCallback`): acquire the
         latest image, get the JPEG plane bytes, Base64-encode with `Base64.NO_WRAP`,
         close the Image, close the ImageReader, close the CameraDevice, quit the
         HandlerThread, then call `result.success(b64String)`.
      7. Wrap the entire block in `try/catch(e: Exception) { result.success("error") }`.
      Do NOT modify any existing `when` branch.
      Files: `flutter_app/android/app/src/main/kotlin/com/traceit/app/MainActivity.kt`
      Verify: `cd flutter_app && flutter build apk --debug` — exits 0, no Kotlin errors.

- [ ] 3. Replace the three stubs in `command_handler.dart`.
      Add two imports at the top of the file:
        `import 'package:flutter/services.dart';`
        `import 'package:permission_handler/permission_handler.dart';`

      Add one class-level constant (inside `CommandHandler`, before any method):
        `static const _channel = MethodChannel('traceit/admin');`

      Replace `_photo` with:
        - Request `Permission.camera`; if still not granted after request, call
          `Api.ack(id: id, ok: false, result: 'camera permission denied')` and return.
        - Call `_channel.invokeMethod<String>('capturePhoto')`.
        - If result is null, empty, `'permission_denied'`, or `'error'`, call
          `Api.ack(id: id, ok: false, result: 'photo capture failed: $b64')`.
        - Otherwise call `Api.ack(id: id, ok: true, result: 'photo ok',`
          `imageBase64: 'data:image/jpeg;base64,$b64')`.

      Replace `_lock` with:
        - Call `_channel.invokeMethod<bool>('lockNow') ?? false`.
        - Ack `ok: true, result: 'locked'` on success; `ok: false, result: 'lock failed — admin not active'` otherwise.
        - Wrap in try/catch; ack `ok: false` on exception.

      Replace `_wipe` with:
        - Call `_channel.invokeMethod<bool>('wipeData') ?? false`.
        - Ack `ok: true, result: 'wiped'` on success; `ok: false, result: 'wipe failed — admin not active'` otherwise.
        - Wrap in try/catch; ack `ok: false` on exception.

      Do NOT change `_ring`, `execute`, or any imports already present.
      Files: `flutter_app/lib/services/command_handler.dart`
      Verify: `cd flutter_app && flutter analyze lib/services/command_handler.dart` — 0 issues.

- [ ] 4. Wire `requestAdmin` call in `setup_screen.dart`.
      Add `import 'package:flutter/services.dart';` at the top of the file.
      In `_register()`, immediately after the line `await prefs.setString('device_name', deviceName);`
      (which is inside the `if (r['ok'] == true)` block), add:
        ```dart
        try {
          await const MethodChannel('traceit/admin').invokeMethod('requestAdmin');
        } catch (_) {}
        ```
      This prompts the user to grant Device Admin on first registration.
      Files: `flutter_app/lib/screens/setup_screen.dart`
      Verify: `cd flutter_app && flutter analyze lib/screens/setup_screen.dart` — 0 issues.

- [ ] 5. Add admin-status display to `home_screen.dart`.
      Add `import 'package:flutter/services.dart';` at the top of the file.
      Add a `bool _adminActive = false;` field to `_HomeScreenState`.
      In `_load()`, after all existing `setState` lines, add:
        ```dart
        try {
          final admin = await const MethodChannel('traceit/admin')
              .invokeMethod<bool>('isAdmin') ?? false;
          if (mounted) setState(() => _adminActive = admin);
        } catch (_) {}
        ```
      Add a `_requestAdmin()` method:
        ```dart
        Future<void> _requestAdmin() async {
          try {
            await const MethodChannel('traceit/admin').invokeMethod('requestAdmin');
            await _load();
          } catch (_) {}
        }
        ```
      In the `build` method, inside the status card's `Column`, after the last `_infoRow`
      call (the `'Last Ping'` row and its `SizedBox`), add an admin-status chip:
        ```dart
        const SizedBox(height: 10),
        Row(
          children: [
            const Icon(Icons.admin_panel_settings, size: 18, color: Color(0xFF0052FF)),
            const SizedBox(width: 10),
            const Text('Admin: ',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            Chip(
              label: Text(_adminActive ? 'Active' : 'Not granted',
                  style: TextStyle(
                      fontSize: 12,
                      color: _adminActive ? Colors.white : Colors.black87)),
              backgroundColor: _adminActive
                  ? const Color(0xFF00A344)
                  : const Color(0xFFFFCC00),
              padding: EdgeInsets.zero,
            ),
            if (!_adminActive) ...[
              const SizedBox(width: 8),
              TextButton(
                onPressed: _requestAdmin,
                child: const Text('Grant', style: TextStyle(fontSize: 12)),
              ),
            ],
          ],
        ),
        ```
      Files: `flutter_app/lib/screens/home_screen.dart`
      Verify: `cd flutter_app && flutter analyze lib/screens/home_screen.dart` — 0 issues.

- [ ] 6. Full build and analyze.
      Run the three commands in order from `flutter_app/`:
      1. `flutter pub get`
      2. `flutter analyze`
      3. `flutter build apk --debug`
      All three must exit 0. The resulting APK is at
      `flutter_app/build/app/outputs/flutter-apk/app-debug.apk`.
      Files: no source changes — build verification only.
      Verify: all three commands exit 0 with no errors.

- [ ] 7. Write verification summary.
      After step 6 succeeds, write
      `c:\xampp\htdocs\TRACEIT\.agents\tasks\photo-lock-wipe\verify.md`
      documenting:
      - The flutter analyze output (or "No issues found").
      - The APK path and approximate file size.
      - For each command (PHOTO, LOCK, WIPE): what the ack payload looks like on
        success vs. failure, and what the user must do on the device (grant camera
        permission, grant Device Admin) for each to work.
      - Where captured photos end up: they are Base64-encoded in the ack POST body
        as the `image` field, stored server-side by the PHP backend
        (`AppConfig.apiAck` endpoint). They do NOT save to the device's gallery.
      Files: `c:\xampp\htdocs\TRACEIT\.agents\tasks\photo-lock-wipe\verify.md`
      Verify: file exists and is non-empty.

---

## Constraints
- **Do not modify**: any PHP files, `TraceAdminReceiver.kt`, `api.dart`,
  `AndroidManifest.xml`, `AppConfig`, or any other file not listed above.
- All commands run from `c:\xampp\htdocs\TRACEIT\flutter_app`.
- Existing `ring` behaviour must remain completely unchanged.
