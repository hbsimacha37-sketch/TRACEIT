# Implementation Plan — Fix RING command and unblock the TRACEIT Flutter build

## Goal

Make the RING command actually play an alarm on the device, and ensure the
Flutter app compiles and builds so the fixed source can be installed. This plan
is grounded in the **actual on-disk code** (read this step), not the prior
`fix-ring-command/plan.md` assumptions, which were written against a different
version of `command_handler.dart` that is not on disk now.

Target: Windows + PowerShell. Flutter commands run from
`c:\xampp\htdocs\TRACEIT\flutter_app`. **This is NOT a git repo — do not run any
git commands and do not commit.**

---

## Key decision — create the files vs. fix the imports: NEITHER

The task states `main.dart` imports two non-existent files
(`screens/splash_screen.dart`, `theme.dart`) and that this blocks compilation.
**Both files already exist on disk and are complete and valid** (verified by
reading them this step):

- `flutter_app/lib/screens/splash_screen.dart` — defines
  `class SplashScreen extends StatefulWidget` (matches `home: const SplashScreen()`
  in main.dart). It routes to `HomeScreen` or `SetupScreen` based on
  `Storage.isRegistered()`. Its imports (`../services/storage.dart`,
  `../theme.dart`, `home_screen.dart`, `setup_screen.dart`) all resolve.
- `flutter_app/lib/theme.dart` — defines `final traceTheme = ThemeData(...)`
  (matches `theme: traceTheme` in main.dart) plus `const kBlue`, `kBlack`,
  `kRed`, `kGreen` (used by `setup_screen.dart` and `splash_screen.dart`).

The full import graph from `main.dart` resolves, and every currently-imported
package (`shared_preferences`, `flutter_background_service`,
`flutter_background_service_android`, `device_info_plus`, `uuid`, `geolocator`,
`battery_plus`, `http`, `camera`, `flutter_local_notifications`) is already
declared in `pubspec.yaml`. **The described compile blocker is not present in the
current on-disk state.** Creating duplicate files would collide with the
existing ones; rewriting main.dart's imports would discard working splash
routing. The minimal, correct action is to leave `splash_screen.dart`,
`theme.dart`, and main.dart's existing imports untouched.

The real remaining build blocker is that the RING fix needs `audioplayers` and
`path_provider`, which are NOT in `pubspec.yaml`, and the alarm asset is NOT
listed under `flutter:` assets. Adding those (genuinely missing) is what unblocks
the build once the RING code references them. This satisfies the constraint "do
not modify pubspec.yaml dependencies unless something is genuinely missing."

---

## Current-state audit (verified by reading each file this step)

| Check | Status | Evidence |
|---|---|---|
| RING fix #1 — `main.dart` `_copyAlarmAsset()` | **MISSING** | main.dart's `main()` only calls `setPreferredOrientations`, `initBackgroundService()`, `runApp`. No such function; no `path_provider`/`shared_preferences` imports. |
| RING fix #2 — `command_handler.dart` audioplayers + DeviceFileSource + LOCK/WIPE stubs | **MISSING** | On-disk file is the OLD version: `_ring` calls `MethodChannel('traceit/admin').invokeMethod('ring')` (the exact `MissingPluginException` in the DB), `_lock` calls `invokeMethod('lockNow')`, `_wipe` calls `invokeMethod('wipeData')`, `_photo` acks `'photo not yet implemented'`. No audioplayers/SharedPreferences/DeviceFileSource. |
| RING fix #3 — `api/command.php` re-deliver expired `sent` leases | **PRESENT** | SELECT clause is `WHERE device_id=$did AND (status='pending' OR (status='sent' AND updated_at < NOW() - INTERVAL 90 SECOND))`. No change needed. |
| `background_service.dart` calls `DartPluginRegistrant.ensureInitialized()` | **MISSING** | `onServiceStart` only registers `setAsForeground`/`setAsBackground`/`stopService` listeners then runs `_sendLocation`/`_pollCommands`. The poll→dispatch path DOES reach `CommandHandler.execute` (`_pollCommands` → `Api.poll(uid)` → `CommandHandler.execute(cmd, cmdId)`), so only the plugin-registration line is missing. |
| `api_service.dart` poll/ack signatures | **OK — do not change** | The file is `lib/services/api.dart` (NOT `api_service.dart`), class `Api`. `poll(String uid)` exists; `ack({required int id, required bool ok, String? result, String? imageBase64})` exists (uses `AppConfig.apiAck` internally; `result` defaults to `'done'`). This does NOT match the task's stated `ack({required String serverUrl, required int commandId, ...})` signature, but the on-disk signature is consistent with EVERY call site (`command_handler` calls `Api.ack(id: id, ok: ..., result: ...)`; `background_service` calls `Api.poll(uid)`). Changing it to the task's version would break all call sites and prevent compilation. |
| `pubspec.yaml` deps + asset | **PARTIALLY MISSING** | `shared_preferences: ^2.2.3` present; `audioplayers` absent; `path_provider` absent; no `assets:` block under `flutter:`. The asset file `flutter_app/assets/mixkit-classic-alarm-995.wav` exists. |
| `command_handler.dart` residual `MethodChannel('traceit/admin')` | **PRESENT (must remove)** | The `_admin` channel const and its 3 usages must all go. |

**Important signature note for the coder:** keep the on-disk signatures unchanged:
`CommandHandler.execute(String cmd, int id)` (positional `cmd`, `id`) and
`Api.ack({required int id, required bool ok, String? result, String? imageBase64})`.
The prior plan's `_handleRing` / `ApiService.ack(serverUrl:, commandId:)` names are
NOT in this codebase — use the real `_ring` / `_lock` / `_wipe` / `Api.ack(id:)` names.

---

## Ordered implementation steps

- [ ] 1. **`pubspec.yaml` — add the two genuinely-missing dependencies and the
      asset declaration.** This must happen before the code edits that import
      them and before `flutter analyze`.
      Add inside the `dependencies:` block (e.g. right after
      `flutter_local_notifications: ^17.2.2`):
      ```yaml
        # Alarm playback for RING command
        audioplayers: ^6.0.0
        # App documents directory for copying the alarm asset to disk
        path_provider: ^2.1.3
      ```
      Add under the existing `flutter:` block, after `uses-material-design: true`:
      ```yaml
        assets:
          - assets/mixkit-classic-alarm-995.wav
      ```
      Do not change any other dependency. Do not remove anything.
      Files: `flutter_app/pubspec.yaml`
      Verify: `flutter pub get` (step 6) exits 0 with no resolution errors.

- [ ] 2. **`main.dart` — add `_copyAlarmAsset()` and call it before
      `initBackgroundService()`.** Depends on step 1 (`path_provider` now in
      pubspec).
      Add three imports at the top (keep all existing imports, including
      `package:flutter/services.dart` which already provides `rootBundle` — do
      NOT re-add it):
      ```dart
      import 'dart:io';
      import 'package:path_provider/path_provider.dart';
      import 'package:shared_preferences/shared_preferences.dart';
      ```
      Replace `main()` so the asset is copied and `alarm_path` is set BEFORE the
      background service starts polling (eliminates the first-poll race where
      `alarm_path` would be empty):
      ```dart
      void main() async {
        WidgetsFlutterBinding.ensureInitialized();
        await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
        await _copyAlarmAsset();   // set 'alarm_path' BEFORE the service starts polling
        await initBackgroundService();
        runApp(const TraceItApp());
      }
      ```
      Add this top-level function (after `main`). It copies the bundled wav to
      the app documents dir as `alarm.wav` and stores the full path under
      SharedPreferences key `alarm_path`. Runs in the main isolate where
      `rootBundle` is reliable, so the background isolate can later play it via
      `DeviceFileSource` (filesystem read, no `rootBundle` needed there). All
      failures are swallowed so it can never block or crash startup:
      ```dart
      /// Copy the bundled alarm wav into the app documents directory and persist
      /// its path under SharedPreferences key 'alarm_path'. Done in the main
      /// isolate (where rootBundle is reliable) so the background isolate can
      /// play it via DeviceFileSource. Silent on any failure — never blocks or
      /// crashes startup; _ring falls back to AssetSource when 'alarm_path' is
      /// empty.
      Future<void> _copyAlarmAsset() async {
        try {
          final dir = await getApplicationDocumentsDirectory();
          final targetPath = '${dir.path}/alarm.wav';
          final file = File(targetPath);
          if (!file.existsSync()) {
            final data = await rootBundle.load('assets/mixkit-classic-alarm-995.wav');
            await file.writeAsBytes(data.buffer.asUint8List());
          }
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('alarm_path', targetPath);
        } catch (_) {}
      }
      ```
      Leave `TraceItApp`, `splash_screen.dart`, and `theme.dart` imports
      untouched.
      Files: `flutter_app/lib/main.dart`
      Verify: `flutter analyze` (step 6) — no errors in main.dart; `rootBundle`
      (from `package:flutter/services.dart`, already imported), `File`
      (`dart:io`), `getApplicationDocumentsDirectory` (`path_provider`),
      `SharedPreferences` (`shared_preferences`) all resolve.

- [ ] 3. **`command_handler.dart` — rewrite `_ring` to use audioplayers with a
      device-file source, and replace the `traceit/admin` LOCK/WIPE calls with
      clean "not implemented" acks.** Depends on step 1 (`audioplayers` now in
      pubspec). Keep `execute(String cmd, int id)` and the switch unchanged;
      keep `_photo` unchanged (out of scope).
      Replace the entire import block with:
      ```dart
      import 'dart:async';

      import 'package:audioplayers/audioplayers.dart';
      import 'package:shared_preferences/shared_preferences.dart';

      import 'api.dart';
      ```
      (Removes `package:flutter/services.dart` — was only used for `MethodChannel`,
      which this edit deletes — and removes the `_admin` channel constant.)
      Replace `_ring` with:
      ```dart
      static Future<void> _ring(int id) async {
        try {
          final player = AudioPlayer();
          await player.setVolume(1.0);
          await player.setReleaseMode(ReleaseMode.loop);
          final prefs = await SharedPreferences.getInstance();
          final alarmPath = prefs.getString('alarm_path') ?? '';
          // Prefer the device-file copy (reliable from the background isolate);
          // fall back to the bundled asset if the copy has not run yet.
          final Source source = alarmPath.isNotEmpty
              ? DeviceFileSource(alarmPath)
              : AssetSource('mixkit-classic-alarm-995.wav');
          await player.play(source);
          // Auto-stop the looping alarm after 60 seconds.
          Timer(const Duration(seconds: 60), () async {
            try {
              await player.stop();
              await player.dispose();
            } catch (_) {}
          });
          await Api.ack(id: id, ok: true, result: 'ringing');
        } catch (e) {
          await Api.ack(id: id, ok: false, result: 'ring failed: $e');
        }
      }
      ```
      Replace `_lock` with:
      ```dart
      static Future<void> _lock(int id) async {
        await Api.ack(
          id: id,
          ok: false,
          result: 'Device lock requires Device Administrator — not yet implemented',
        );
      }
      ```
      Replace `_wipe` with:
      ```dart
      static Future<void> _wipe(int id) async {
        await Api.ack(
          id: id,
          ok: false,
          result: 'Device wipe requires Device Administrator — not yet implemented',
        );
      }
      ```
      Leave `_photo` exactly as-is (`await Api.ack(id: id, ok: false, result: 'photo not yet implemented');`).
      Leave `execute` and its switch unchanged.
      Notes: `AssetSource('mixkit-classic-alarm-995.wav')` uses NO `assets/`
      prefix — audioplayers' `AudioCache` prepends `assets/`, resolving to the
      pubspec key `assets/mixkit-classic-alarm-995.wav`. `DeviceFileSource` and
      `Source` are exported by `package:audioplayers/audioplayers.dart`.
      Files: `flutter_app/lib/services/command_handler.dart`
      Verify: `flutter analyze` (step 6) — no errors, no `unused_import`;
      `AudioPlayer`, `Source`, `DeviceFileSource`, `AssetSource`,
      `ReleaseMode`, `Timer`, `SharedPreferences`, `Api.ack` all resolve; and no
      remaining `MethodChannel` / `traceit/admin` references in the file.

- [ ] 4. **`background_service.dart` — register Flutter plugins in the
      background isolate.** Add one line as the FIRST statement inside
      `onServiceStart(ServiceInstance service)`, before the
      `if (service is AndroidServiceInstance)` listener setup:
      ```dart
      DartPluginRegistrant.ensureInitialized();
      ```
      This makes the `audioplayers` platform channel work inside the
      `flutter_background_service` isolate (where `_ring` runs). Do not add a
      manual import — `DartPluginRegistrant` is a symbol generated by
      `flutter pub get` and is available app-wide without import (standard
      flutter_background_service pattern). If the analyzer reports it
      undefined, run `flutter pub get` (it generates the registrant); do NOT
      hand-add an import. Do not change `_sendLocation`, `_pollCommands`, the
      60s `Timer.periodic`, or anything else.
      Files: `flutter_app/lib/services/background_service.dart`
      Verify: `flutter analyze` (step 6) — no errors; `DartPluginRegistrant`
      resolves.

- [ ] 5. **`api/command.php` — read-only confirm, no edit.** The 90-second
      lease re-delivery clause is already present (verified). Do not modify the
      `UPDATE ... SET status='sent'` line or the two `json_out(...)` calls.
      Files: `api/command.php` (read-only)
      Verify: open the file and confirm the SELECT `WHERE` clause still reads
      `WHERE device_id=$did AND (status='pending' OR (status='sent' AND updated_at < NOW() - INTERVAL 90 SECOND))`.

- [ ] 6. **Resolve, analyze, and (optionally) build.** Run these from
      `c:\xampp\htdocs\TRACEIT\flutter_app`. Depends on steps 1–4 being done.
      - `flutter pub get` — expected: exit 0, prints `Got dependencies!`, no
        resolution errors. (Generates `DartPluginRegistrant` used in step 4.)
      - `flutter analyze` — expected: `No issues found!` (exit 0), or at most
        pre-existing warnings in untouched files. Specifically: **0 errors** and
        **no new warnings** in `lib/main.dart`,
        `lib/services/command_handler.dart`, and
        `lib/services/background_service.dart`; no `unused_import`; no
        `uri_does_not_exist` / `undefined name` for `audioplayers`,
        `path_provider`, `DeviceFileSource`, `Source`, `AssetSource`,
        `DartPluginRegistrant`, `rootBundle`, `File`, `SharedPreferences`.
      - (optional) `flutter build apk --debug` — expected: exit 0 and produces
        `build\app\outputs\flutter-apk\app-debug.apk`. Confirms the whole app
        (including native Android) compiles end-to-end. Slow; run if a full
        build is wanted before installing on the device.
      Files: none (verification only)
      Verify: the three commands above produce the expected results.

---

## Verification checklist (every required check)

- [ ] **RING fix #1 (`main.dart` `_copyAlarmAsset`)** — present; copies
      `assets/mixkit-classic-alarm-995.wav` to app docs dir, writes path to
      SharedPreferences key `alarm_path`; called before `initBackgroundService`.
      Confirmed by `flutter analyze` (step 6) with no errors in main.dart.
- [ ] **RING fix #2 (`command_handler.dart`)** — `_ring` uses
      `DeviceFileSource(alarmPath)` from `alarm_path` with `AssetSource(...)`
      fallback; `_lock`/`_wipe` ack `ok:false` with the "not yet implemented"
      messages; no `MethodChannel('traceit/admin')` anywhere. Confirmed by
      `flutter analyze` + a read of the file showing no `traceit/admin`.
- [ ] **RING fix #3 (`api/command.php`)** — SELECT re-delivers expired `sent`
      rows. Confirmed by step 5 (read-only).
- [ ] **`background_service.dart`** — `DartPluginRegistrant.ensureInitialized()`
      is the first statement of `onServiceStart`, before command handlers run;
      the poll/dispatch path still reaches `CommandHandler.execute` (unchanged
      `_pollCommands` → `Api.poll(uid)` → `CommandHandler.execute(cmd, cmdId)`).
      Confirmed by `flutter analyze`.
- [ ] **API signatures** — `lib/services/api.dart` has `poll(String uid)` and
      `ack({required int id, required bool ok, String? result, String? imageBase64})`,
      consistent with all call sites. **No change made** (the task's
      `serverUrl`/`commandId` signature does not match this codebase).
- [ ] **`pubspec.yaml` deps + asset** — `audioplayers: ^6.0.0`,
      `path_provider: ^2.1.3`, `shared_preferences: ^2.2.3` all present; asset
      `assets/mixkit-classic-alarm-995.wav` listed under `flutter:` assets; the
      wav file exists at `flutter_app/assets/mixkit-classic-alarm-995.wav`.
      Confirmed by `flutter pub get` exiting 0.
- [ ] **`command_handler.dart`** — no remaining `MethodChannel` /
      `traceit/admin` references; uses `Api.ack(id: id, ...)` (the real
      signature). Confirmed by `flutter analyze` + reading the file.
- [ ] **Compile/blocker** — `splash_screen.dart` and `theme.dart` left in place
      (they already exist and are valid); no create/fix-imports work needed.
      Confirmed by `flutter analyze` resolving the whole import graph with 0
      errors.

---

## Verification commands the coder must run

Working directory for all: `c:\xampp\htdocs\TRACEIT\flutter_app`

```powershell
cd c:\xampp\htdocs\TRACEIT\flutter_app
flutter pub get
flutter analyze
# optional, slow:
flutter build apk --debug
```

Expected: `flutter pub get` exits 0 (`Got dependencies!`); `flutter analyze`
reports `No issues found!` (or only pre-existing warnings, 0 errors); the
optional `flutter build apk --debug` exits 0 and writes
`build\app\outputs\flutter-apk\app-debug.apk`.

### On-device final acceptance (after install)

Rebuild + reinstall the app (`flutter run` for a fast debug test, or install the
`app-debug.apk` from step 6). Send a RING from the dashboard, then:
```sql
SELECT id, command, status, result FROM commands WHERE device_id=14 ORDER BY id DESC LIMIT 5;
```
Expected: the newest RING row has `status='done'` and `result='ringing'`, and the
phone audibly plays the alarm for ~60s. A LOCK and a WIPE each ack
`status='failed'` with `result='Device lock requires Device Administrator — not
yet implemented'` / `'Device wipe requires Device Administrator — not yet
implemented'` (clean "not implemented", NOT a `MissingPluginException`). If RING
shows `status='failed'` with an asset/`rootBundle`/`DeviceFileSource` load
error, confirm SharedPreferences key `alarm_path` is populated on the device
(i.e. `_copyAlarmAsset` ran before the first poll) — it should be, because step 2
calls it before `initBackgroundService()`.

---

## Out of scope (do not implement)

- A native `MainActivity.kt` `traceit/admin` `MethodCallHandler` for real
  lock/wipe — LOCK/WIPE are stubbed at the Dart layer per the task.
- Changing the `command.php` `UPDATE ... SET status='sent'` line.
- Implementing the PHOTO command (leave the existing stub ack).
- Removing or version-changing any existing pubspec dependency.
- Touching `splash_screen.dart`, `theme.dart`, or main.dart's existing imports.
- Changing `api.dart`'s `poll`/`ack` signatures.

## Notes for the implementer

- Keep the real on-disk signatures: `CommandHandler.execute(String cmd, int id)`
  and `Api.ack({required int id, required bool ok, String? result, String? imageBase64})`.
  The prior plan's `_handleRing` / `ApiService.ack(serverUrl:, commandId:)`
  names belong to a version that is not on disk — do not invent them.
- `AssetSource('mixkit-classic-alarm-995.wav')` — NO `assets/` prefix
  (audioplayers `AudioCache` prepends `assets/`). `rootBundle.load(...)` in
  `_copyAlarmAsset` DOES use the full key `assets/mixkit-classic-alarm-995.wav`.
- Not a git repo. Do not run git or commit. Keep changes minimal and focused on
  making RING work and the app compile.
