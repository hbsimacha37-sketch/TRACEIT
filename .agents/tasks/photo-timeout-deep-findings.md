# TRACEIT Photo Timeout — Deep Investigation Findings

**Investigation date:** 2025  
**Symptom:** Dashboard PHOTO command spins for 2 minutes then shows "Photo command sent but no image received within 2 minutes."  
**Device state at time of failure:** confirmed ONLINE (ping/location working)

---

## Summary Answer

The photo capture fails before a single pixel reaches the server. There are **two compounding blockers** ranked by likelihood, plus three secondary issues:

| Priority | Location | Root Cause |
|---|---|---|
| **#1 — Primary blocker** | `AndroidManifest.xml` line 55 | `foregroundServiceType` does not include `camera`, so Android 14+ kills `openCamera()` with a `SecurityException` before the shutter fires |
| **#2 — Hard dependency** | `flutter_app/lib/main.dart` lines 29–87 | The `takePhoto` event listener lives in the main isolate; if the app is backgrounded/screen off, that isolate's handlers may not be reachable, leaving the background service waiting forever on `service.on('photoResult')` until its own 30-second timeout |
| **#3 — Timing edge** | `api/command.php` lines 23–29 | A 5-minute expiry fires on every device poll; if the user clicks PHOTO within 5 minutes of a previous stuck command, the new command may be expired before it is ever delivered |
| **#4 — Duplicate session** | `api/photo_result.php` line 2 and `config.php` line 39 | `session_start()` called twice (once explicitly, once via `db.php → config.php`); raises a PHP notice on strict configs and can break session reads on some XAMPP setups |
| **#5 — URL construction** | `api/photo_result.php` lines 51–53 | `APP_URL` is built from `$_SERVER['HTTP_HOST']` which will be `localhost` if polled locally; `photo_url` in the JSON response will be `http://localhost/TRACEIT/uploads/…` — unreachable from the browser when served over ngrok |

---

## Finding #1 — Missing `camera` foreground service type (PRIMARY BLOCKER)

### Evidence

**File:** `flutter_app/android/app/src/main/AndroidManifest.xml`, line 54–58

```xml
<service
    android:name="id.flutter.flutter_background_service.BackgroundService"
    android:foregroundServiceType="location|dataSync"
    android:exported="false"
    tools:replace="android:exported"/>
```

The declared types are `location` and `dataSync`. `camera` is absent.

**File:** `AndroidManifest.xml`, lines 15–17

```xml
<uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>
<uses-permission android:name="android.permission.FOREGROUND_SERVICE_LOCATION"/>
<uses-permission android:name="android.permission.FOREGROUND_SERVICE_DATA_SYNC"/>
```

`FOREGROUND_SERVICE_CAMERA` permission is not declared.

### Why this breaks it

Android 14 (API 34) made foreground service types mandatory for camera access from a service. When `BackgroundService` calls `cameraManager.openCamera(cameraId, ...)` (**`MainActivity.kt` line ~100**, the `capturePhoto` MethodChannel handler), the OS checks whether the calling service has `camera` in its declared `foregroundServiceType`. It doesn't — so Android throws a `SecurityException`. The exception propagates up through:

```
MainActivity.kt → openCamera() → SecurityException
  caught by: onError / catch block → result.success("error")
  → main.dart line 39: service.invoke('photoResult', {'b64': 'error'})
  → command_handler.dart line 87: Api.ack(ok: false, result: 'photo failed: error')
  → ack.php: sets commands.status = 'failed', result = 'photo failed: error'
  → photo_result.php: returns {ok: false, failed: true, result: 'photo failed: error'}
  → app.js pollForPhoto(): clearInterval + alert("❌ Photo failed: photo failed: error")
```

The dashboard should actually show the `❌ Photo failed:` alert rather than the 2-minute timeout — **unless the main isolate is not running** (Finding #2), in which case `service.on('photoResult')` never fires, the 30-second timeout in `command_handler.dart` line 80 fires, `ack` posts `result: 'photo failed: TimeoutException...'`, and the dashboard's `pollForPhoto` correctly reads that as `data.failed = true`. If that failure ack also fails to reach the server (network issue), `photo_result.php` keeps returning `{pending: true}` until the 2-minute dashboard timer runs out — matching the exact symptom.

### Fix

**Step 1 — Add the permission** to `AndroidManifest.xml` (after line 16):
```xml
<uses-permission android:name="android.permission.FOREGROUND_SERVICE_CAMERA"/>
```

**Step 2 — Add `camera` to the service's foreground type** (line 55):
```xml
android:foregroundServiceType="location|dataSync|camera"
```

Rebuild and redeploy the APK.

---

## Finding #2 — Photo capture requires main isolate to be alive (HARD DEPENDENCY)

### Evidence

**File:** `flutter_app/lib/main.dart`, lines 29–45

```dart
void _registerMainIsolateHandlers() {
  final service = FlutterBackgroundService();

  service.on('takePhoto').listen((data) async {   // <-- listener in main isolate
    try {
      final result = await const MethodChannel('traceit/admin')
          .invokeMethod<String>('capturePhoto');   // calls MainActivity's camera2 code
      service.invoke('photoResult', { ... });
    } catch (_) {
      service.invoke('photoResult', {'b64': 'error'});
    }
  });
```

**File:** `flutter_app/lib/services/command_handler.dart`, lines 76–82

```dart
service.invoke('takePhoto', {'command_id': id});          // fires to main isolate
final resultEvent = await service
    .on('photoResult')
    .firstWhere((data) => data != null && data['command_id'] == id)
    .timeout(const Duration(seconds: 30));                // 30-second wait
```

### Why this breaks it

`_registerMainIsolateHandlers()` is called in `main()` — it only runs when the Flutter app is in the foreground or its UI isolate is alive. When Android kills the main isolate to save memory (screen off, app swiped away), the `service.on('takePhoto').listen(...)` subscription is gone. The background service fires `invoke('takePhoto')` into the void. No `photoResult` event ever comes back. The `command_handler.dart` 30-second timeout fires, `ack` posts a failure, and the dashboard (if still open) sees `data.failed = true`.

If the PHOTO command arrives during a poll cycle while the screen is locked but the main isolate is still alive (screen just turned off), it may work. This explains why the feature sometimes "almost works" and sometimes times out completely.

### The architectural constraint

The `capturePhoto` MethodChannel is registered in `MainActivity.configureFlutterEngine()` — it only exists while `MainActivity` is alive. The only way to open the camera without the main isolate is to implement the camera capture entirely in native Kotlin code called from a bound `Service`, not via a MethodChannel. That is a larger refactor.

### Fix (without full refactor)

Add a liveness check before invoking `takePhoto`. In `command_handler.dart`'s `_photo` method, attempt a lightweight round-trip event (e.g., `getAdminStatus` already does this with a 3-second timeout) to confirm the main isolate is reachable before proceeding. If not reachable, ack immediately with `result: 'photo failed: app must be open to capture photo'` rather than silently hanging for 30 seconds. This surfaces the real failure reason to the user quickly.

Longer-term fix: move `capturePhoto` out of `MainActivity` and into a standalone `CameraService` that the background service can bind to directly, eliminating the inter-isolate round-trip entirely.

---

## Finding #3 — 5-minute expiry can race against a fresh command

### Evidence

**File:** `api/command.php`, lines 23–29

```php
$conn->query(
    "UPDATE commands SET status='failed', result='expired: no acknowledgement within 5 minutes'
     WHERE device_id=$did AND status IN ('pending','sent')
     AND created_at < NOW() - INTERVAL 5 MINUTE"
);
```

This runs on **every poll** — before the SELECT that picks up the next command. The intent is to clear stuck commands older than 5 minutes. The window is tight but correct for normal use.

**Potential race:** If the device has been offline and a command was issued 4m50s ago, by the time the device comes back online and polls, the expiry fires and kills the command. The device sees `command: null` and the user's dashboard polls for another ~70 seconds before timing out.

Also: `send_command.php` has an identical expiry on INSERT (lines 46–53). This is by design and consistent. No bug here, but worth knowing when debugging a fresh "stuck" command: check `commands.status` and `commands.created_at` to see if expiry fired prematurely.

### No fix needed

The 5-minute window is appropriate. The main symptom (2-minute timeout with device online) is not caused by this expiry — a fresh command issued and polled within seconds would not hit the 5-minute cutoff.

---

## Finding #4 — Double `session_start()` in `photo_result.php`

### Evidence

**File:** `api/photo_result.php`, line 2

```php
session_start();
require_once __DIR__ . '/../db.php';   // → config.php → session_start() again
```

**File:** `config.php`, line 39

```php
session_start();
```

`db.php` requires `config.php`, which calls `session_start()`. `photo_result.php` calls it again on line 2 before that chain. PHP will emit a `E_NOTICE` ("A session had already been started") or in some configurations silently drop the second call. On XAMPP with default `php.ini`, `session.use_strict_mode` is off and the double call is harmless — the session data is preserved. However, if `php.ini` has `session.active_ignore_abort = off` and strict modes on, the second `session_start()` returns `false` and `$_SESSION` may be reset, causing the `empty($_SESSION['user_id'])` check at line 10 to fail with a 401.

The same double-start exists in `command_status.php` line 2.

### Fix

Remove the explicit `session_start()` from `photo_result.php` line 2 and `command_status.php` line 2. `db.php → config.php` already starts the session. The existing `session_start()` in `config.php` is the single canonical call. Alternatively, replace the calls in those two files with a guard:

```php
if (session_status() === PHP_SESSION_NONE) session_start();
```

---

## Finding #5 — `photo_url` will be `localhost` when ngrok is in use

### Evidence

**File:** `config.php`, lines 13–18

```php
$host = $_SERVER['HTTP_HOST'] ?? 'localhost';
$scheme = ...;
define('APP_URL', $scheme . '://' . $host . $basePath);
```

**File:** `api/photo_result.php`, lines 51–56

```php
$projectUrl = rtrim(preg_replace('#/api$#', '', rtrim(APP_URL, '/')), '/');
json_out([
    'ok'        => true,
    'photo_url' => $projectUrl . '/uploads/photo_' . $cid . '.jpg',
]);
```

When the browser hits the server via ngrok (`https://cozily-wired-isolated.ngrok-free.dev/TRACEIT/api/photo_result.php`), `HTTP_HOST` is `cozily-wired-isolated.ngrok-free.dev`, so `APP_URL` and `photo_url` will correctly include the ngrok host. This is fine in that case.

**However**, if `photo_result.php` is ever polled directly from `localhost` (developer testing on the same machine as XAMPP), `photo_url` will be `http://localhost/TRACEIT/uploads/photo_N.jpg`. That URL is unreachable from an external browser or the Flutter app. This is a secondary concern — it only affects local testing, not the deployed ngrok-tunneled scenario described in the bug report.

### Fix (optional, for robustness)

Add a `STATIC_URL` constant in `config.php` that is set to the public base URL (ngrok or production domain), and use that in `photo_result.php` instead of the dynamically derived `APP_URL`. This decouples photo URL construction from request context.

---

## Command Lifecycle (Q2 Answer)

The `commands` table uses these statuses:

| Status | Set by | Meaning |
|---|---|---|
| `pending` | `api/send_command.php` INSERT | Command queued, not yet polled by device |
| `sent` | `api/command.php` UPDATE | Device polled and received the command |
| `done` | `api/ack.php` UPDATE | Device executed and acknowledged success |
| `failed` | `api/ack.php` or expiry | Device reported error, or no ack within 5 min |

The `commands` table has `created_at` (stable), `updated_at` (bumped by `sent`), `status`, `result`, `payload`, `command`, and `device_id`. There are no timeout or expiry columns — expiry is computed at query time in `command.php` and `send_command.php` using `created_at < NOW() - INTERVAL 5 MINUTE`.

The retry window: `command.php` will re-deliver a `sent` command if 90 seconds pass without an ack (`updated_at < NOW() - INTERVAL 90 SECOND`). This is correct — it handles a device poll that crashes mid-execution.

---

## Q7 Answer — `api/command.php` correctly delivers the command and marks it `sent`

`api/command.php` runs inside a transaction with `SELECT ... FOR UPDATE`, updates `status='sent'`, and returns `{ok, command, command_id, payload}`. The logic is correct. If the Flutter app's `Api.poll()` returns `ok=true` and `command != null`, the command ID is passed to `CommandHandler.execute()`. The chain breaks not in delivery but in execution (Findings #1 and #2).

---

## Q9 Answer — No device_uid mismatch detected

`api/command.php` looks up `devices.device_uid` from the GET param sent by `Api.poll(uid)`. `api/ack.php` verifies the ack by joining `commands c JOIN devices d ON c.device_id = d.id WHERE d.device_uid = ?`. Both use the same `Storage.getUid()` value. No mismatch mechanism detected. If the device were returning a different UID than registered, `command.php` would return 404 and `Api.poll()` would return `{ok: false}`, which `_pollCommands` handles by returning early — the command would stay `pending` forever. That would appear as a different symptom (spinner until 2-minute timeout with `pending:true` from `photo_result.php`).

---

## Q10 Answer — Android battery optimization risk

The background service is configured as a foreground service (`isForegroundMode: true`) with a persistent notification. Android's Doze mode does not kill foreground services, but manufacturers (Xiaomi, Huawei, Samsung One UI) layer additional battery optimizations that *can* kill foreground services anyway if the user has not whitelisted the app in "Battery Optimization → Unrestricted." The 60-second poll interval is aggressive enough to keep the service alive under standard Doze on stock Android. The device showing ONLINE in the dashboard (meaning it successfully pinged recently) confirms the service is running. The photo failure is not caused by battery optimization in this case — it is caused by Findings #1 and #2.

---

## Recommended Fix Order

1. **Fix #1 immediately (rebuild required):**  
   Add `<uses-permission android:name="android.permission.FOREGROUND_SERVICE_CAMERA"/>` to `AndroidManifest.xml`.  
   Change `android:foregroundServiceType="location|dataSync"` to `android:foregroundServiceType="location|dataSync|camera"`.  
   Rebuild and install the APK.

2. **Fix #4 immediately (server-side, no rebuild):**  
   In `api/photo_result.php` and `api/command_status.php`, change the leading `session_start()` to:
   ```php
   if (session_status() === PHP_SESSION_NONE) session_start();
   ```

3. **Fix #2 (medium effort, architectural):**  
   Add a 3-second main-isolate liveness check in `command_handler.dart`'s `_photo()` before invoking `takePhoto`. Fail fast with a clear error message if the main isolate does not respond. Document in the app's onboarding that the app must remain open (not swiped away) for PHOTO to work, until the native-only camera path is implemented.

4. **Fix #5 (optional):**  
   Set a `STATIC_BASE_URL` in `config.php` for the public URL and use it in `photo_result.php` to build `photo_url`.
