# Implementation Plan — Fix RING command and related issues

## Goal

Make the RING command actually play on the device, harden RING against the
background-isolate asset-loading failure, replace the unimplemented
`traceit/admin` LOCK/WIPE channel calls with clean "not implemented" acks, and
fix the `command.php` retry gap so expired `sent` leases are re-delivered.

## Context (confirmed against the actual code on disk)

- **Investigation report**: `.agents/tasks/investigate-ring-command/report.md`.
  Root cause was a stale installed build whose `_handleRing` called
  `MethodChannel('traceit/admin').invokeMethod('ring')` (no native handler →
  `MissingPluginException`). The on-disk source was already rewritten to
  audioplayers, but two forward risks remain: (A) RING loads the asset via
  `AssetSource` (= `rootBundle`) inside the `flutter_background_service`
  isolate, which only calls `DartPluginRegistrant.ensureInitialized()` —
  unreliable; (B) LOCK/WIPE still hit the unimplemented `traceit/admin` channel.
- **`ApiService.ack` signature** (`flutter_app/lib/services/api_service.dart`):
  `ack({required String serverUrl, required int commandId, required bool ok, String result = 'done', String? imageBase64})`.
  The brief's `ack(serverUrl:, commandId:, ok: false, result: '...')` calls match
  exactly (all four are named params; `result` is optional-with-default but is
  being passed explicitly).
- **`commands` table** (`install.php`): `status ENUM('pending','sent','done','failed')`,
  `updated_at DATETIME DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP`.
  This matters for the `command.php` change: `ON UPDATE CURRENT_TIMESTAMP` only
  fires when a column's value actually changes. The brief keeps the
  `UPDATE ... SET status='sent'` as-is. On re-delivery of an already-`sent` row,
  setting `status='sent'` is a no-op value change, so `updated_at` will NOT
  refresh on that re-delivery UPDATE — but that is fine, because the re-delivery
  executes the command and the phone sends an ack (`ack.php` flips `status` to
  `done`/`failed`, a real value change that refreshes `updated_at` and removes
  the row from the re-delivery pool). So the lease design is self-correcting
  and the brief's "keep UPDATE as-is" instruction is sound.
- **pubspec.yaml** already declares `path_provider: ^2.1.3`,
  `audioplayers: ^6.0.0`, `shared_preferences: ^2.2.3` and the asset
  `assets/mixkit-classic-alarm-995.wav`. The asset file physically exists at
  `flutter_app/assets/mixkit-classic-alarm-995.wav`. **No pubspec changes.**
- **main.dart** already imports `package:flutter/services.dart` (used by
  `SystemChrome`), so `rootBundle` is already available — do NOT re-add that
  import. Only `path_provider`, `dart:io`, and `shared_preferences` are missing.
- **command_handler.dart** imports `package:path_provider/path_provider.dart`
  but never uses it (pre-existing unused import). It will remain unused after
  these edits, so it is removed to keep `flutter analyze` clean.

The plan does NOT modify behavior beyond what the brief specifies. No native
Kotlin/`MainActivity` work is in scope — LOCK/WIPE are stubbed at the Dart
layer per the brief.

---

## Ordered implementation steps

- [ ] 1. **`api/command.php` — re-deliver expired `sent` leases.**
      Change ONLY the `SELECT` query `WHERE` clause so the poll also picks up
      `sent` rows whose lease (90s) has expired. Keep the `UPDATE ... SET
      status='sent'` and both `json_out(...)` calls byte-for-byte unchanged.

      Replace this query (the `$row = $conn->query(...)` block):

      ```php
      $row = $conn->query(
          "SELECT id, command, payload FROM commands
           WHERE device_id=$did AND status='pending'
           ORDER BY id ASC LIMIT 1"
      )->fetch_assoc();
      ```

      with:

      ```php
      $row = $conn->query(
          "SELECT id, command, payload FROM commands
           WHERE device_id=$did AND (status='pending' OR (status='sent' AND updated_at < NOW() - INTERVAL 90 SECOND))
           ORDER BY id ASC LIMIT 1"
      )->fetch_assoc();
      ```

      Leave the next lines exactly as-is:
      ```php
      if ($row) {
          $conn->query("UPDATE commands SET status='sent' WHERE id=" . (int)$row['id']);
          json_out([...]);
      }
      json_out(['ok' => true, 'command' => null]);
      ```
      `$did` is `(int)`-cast so the interpolated `device_id=$did` stays
      injection-safe; the new clause adds no user input, so no extra escaping
      is needed.

      Files: `api/command.php`
      Verify: run the exact modified SELECT against the DB (see checklist step 3) and confirm it parses and returns rows as expected.

- [ ] 2. **`flutter_app/lib/main.dart` — copy the alarm asset to the device documents dir at startup.**
      Add three imports (the existing `package:flutter/services.dart` already
      provides `rootBundle`; do not re-add it). The new import block becomes:

      ```dart
      import 'dart:io';

      import 'package:flutter/material.dart';
      import 'package:flutter/services.dart';
      import 'package:flutter_background_service/flutter_background_service.dart';
      import 'package:path_provider/path_provider.dart';
      import 'package:shared_preferences/shared_preferences.dart';

      import 'screens/splash_screen.dart';
      import 'services/background_service.dart';
      import 'theme.dart';
      ```

      Replace `main()` and add a new top-level `_copyAlarmAsset()` function.
      The whole function body is wrapped in `try/catch` that swallows all
      errors silently so it can never block or crash startup. It writes the
      full file path to SharedPreferences key `alarm_path`.

      ```dart
      void main() async {
        WidgetsFlutterBinding.ensureInitialized();
        await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
        await initBackgroundService();
        await _copyAlarmAsset(); // never throws; sets 'alarm_path' if possible
        runApp(const TraceItApp());
      }

      /// Copy the bundled alarm wav into the app documents directory and persist
      /// its path under SharedPreferences key 'alarm_path'. Done in the main
      /// isolate (where rootBundle is reliable) so the background isolate can
      /// play it via DeviceFileSource. Silently no-ops on any failure so it can
      /// never block startup.
      Future<void> _copyAlarmAsset() async {
        try {
          final dir = await getApplicationDocumentsDirectory();
          final targetPath = '${dir.path}/alarm.wav';
          final file = File(targetPath);
          // Only copy if missing — content is static, so skip redundant I/O.
          if (!file.existsSync()) {
            final data = await rootBundle.load('assets/mixkit-classic-alarm-995.wav');
            await file.writeAsBytes(data.buffer.asUint8List());
          }
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('alarm_path', targetPath);
        } catch (_) {
          // Silent: never block or crash startup. _handleRing falls back to
          // AssetSource when 'alarm_path' is empty.
        }
      }
      ```

      The `TraceItApp` class is untouched.

      Files: `flutter_app/lib/main.dart`
      Verify: `flutter analyze` in `flutter_app` — no errors in `main.dart`; `rootBundle`, `File`, `getApplicationDocumentsDirectory`, `SharedPreferences` all resolve.

- [ ] 3. **`flutter_app/lib/services/command_handler.dart` — RING uses device file; LOCK/WIPE stubbed.**
      Three edits in this one file:

      (a) **Imports**: add `shared_preferences`; remove the now-unused
      `package:flutter/services.dart` (was only used for `MethodChannel`,
      which the LOCK/WIPE edits remove) and the pre-existing-unused
      `package:path_provider/path_provider.dart` (never referenced in this
      file). The new import block:

      ```dart
      import 'dart:convert';
      import 'dart:io';
      import 'dart:async';

      import 'package:audioplayers/audioplayers.dart';
      import 'package:camera/camera.dart';
      import 'package:shared_preferences/shared_preferences.dart';

      import 'api_service.dart';
      ```

      (b) **`_handleRing` — prefer device file, fall back to asset.**
      Replace the single line

      ```dart
      await _player!.play(AssetSource('mixkit-classic-alarm-995.wav'));
      ```

      with:

      ```dart
      // Resolve the alarm source: prefer the device-file copy (reliable from
      // the background isolate), fall back to the bundled asset.
      final prefs = await SharedPreferences.getInstance();
      final alarmPath = prefs.getString('alarm_path') ?? '';
      final Source source = alarmPath.isNotEmpty
          ? DeviceFileSource(alarmPath)
          : AssetSource('mixkit-classic-alarm-995.wav');
      await _player!.play(source);
      ```

      `DeviceFileSource` and `Source` are exported by `package:audioplayers/audioplayers.dart`
      (already imported). Keep the rest of `_handleRing` identical: the
      `stop`/`dispose` of any prior player, `setVolume(1.0)`,
      `setReleaseMode(ReleaseMode.loop)`, the 60-second auto-stop `Timer`, and
      the `ok:true, result:'ringing'` / `ok:false, result:'ring failed: $e'`
      acks.

      (c) **`_handleLock` and `_handleWipe` — replace the `traceit/admin`
      MethodChannel calls with "not implemented" acks.** Replace each method's
      entire body (including its `try/catch`) with a single `ApiService.ack`
      call. No `MethodChannel`, no `try/catch`:

      ```dart
      static Future<void> _handleLock({
        required String serverUrl,
        required int commandId,
      }) async {
        await ApiService.ack(
          serverUrl: serverUrl,
          commandId: commandId,
          ok: false,
          result: 'Device lock requires Device Administrator — not yet implemented',
        );
      }
      ```

      ```dart
      static Future<void> _handleWipe({
        required String serverUrl,
        required int commandId,
      }) async {
        await ApiService.ack(
          serverUrl: serverUrl,
          commandId: commandId,
          ok: false,
          result: 'Device wipe requires Device Administrator — not yet implemented',
        );
      }
      ```

      `_handlePhoto` and the `execute` switch are unchanged.

      Files: `flutter_app/lib/services/command_handler.dart`
      Verify: `flutter analyze` in `flutter_app` — no errors and no `unused_import` warning for the two removed imports; `SharedPreferences`, `DeviceFileSource`, `Source`, `AssetSource`, `ApiService.ack` all resolve.

- [ ] 4. **`flutter_app/pubspec.yaml` — confirm only, no edits.**
      Confirm the three dependencies are present with the pinned versions and
      the asset is declared (all verified already present):
      ```yaml
      path_provider: ^2.1.3
      audioplayers: ^6.0.0
      shared_preferences: ^2.2.3
      ...
      assets:
        - assets/mixkit-classic-alarm-995.wav
      ```
      Do not modify the file.

      Files: `flutter_app/pubspec.yaml` (read-only confirmation)
      Verify: `flutter pub get` (step 5) resolves with no missing-dependency errors.

- [ ] 5. **Resolve dependencies.**
      Run from inside `c:\xampp\htdocs\TRACEIT\flutter_app`:

      ```powershell
      cd c:\xampp\htdocs\TRACEIT\flutter_app
      flutter pub get
      ```

      Verify: command exits with code 0 and prints no resolve errors (it should
      print `Got dependencies!` or equivalent). This must run before
      `flutter analyze` so the analyzer can resolve `shared_preferences` /
      `path_provider` / `audioplayers`.

---

## Verification checklist

Run these in order. Each must pass before declaring the task done.

1. **pub get exits 0** — `cd c:\xampp\htdocs\TRACEIT\flutter_app; flutter pub get`
   exits 0 with no dependency-resolution errors.

2. **imports valid + no syntax errors** — `cd c:\xampp\htdocs\TRACEIT\flutter_app; flutter analyze`
   reports **no errors** and **no new warnings** in `lib/main.dart` and
   `lib/services/command_handler.dart`. Specifically:
   - No `undefined name`/`uri_does_not_exist` for `rootBundle`, `File`,
     `getApplicationDocumentsDirectory`, `SharedPreferences`,
     `DeviceFileSource`, `Source`, `AssetSource`.
   - No `unused_import` warning for the removed
     `package:flutter/services.dart` and `package:path_provider/path_provider.dart`
     imports in `command_handler.dart`.
   (Pre-existing warnings in other files are out of scope and acceptable.)

3. **SQL correct** — run the modified `SELECT` against the TRACEIT database
   (MySQL CLI or phpMyAdmin), substituting a real `device_id` (the active phone
   is `14`):
   ```sql
   SELECT id, command, payload FROM commands
   WHERE device_id=14
     AND (status='pending' OR (status='sent' AND updated_at < NOW() - INTERVAL 90 SECOND))
   ORDER BY id ASC LIMIT 1;
   ```
   Expected: executes with no SQL error. Then sanity-check the lease boundary:
   - A `pending` row IS selected.
   - A `sent` row with `updated_at` older than 90s IS selected.
   - A `sent` row with `updated_at` within the last 90s is NOT selected.
   (Use `UPDATE commands SET status='sent', updated_at=NOW() - INTERVAL 100 SECOND
   WHERE id=<test_id>;` to stage a stale row if none exists, then confirm it is
   selected, and clean up the test row afterward.)

4. **Live poll still works (smoke)** — with the ngrok tunnel and Apache up,
   issue the same GET the app uses and confirm a 200 JSON response:
   `https://<your-ngrok-host>/TRACEIT/api/command.php?device_uid=<active_device_uid>`
   returns `{"ok":true,"command":null}` (or a command payload) with HTTP 200.
   This confirms the modified `command.php` still executes end-to-end.

5. **End-to-end RING (manual, on-device, final acceptance)** — rebuild and
   reinstall the app so the on-disk source actually runs
   (`cd flutter_app; flutter clean; flutter pub get; flutter run` for a fast
   debug test, or `flutter build apk --debug` then install). Send a RING from
   the dashboard, then check the DB:
   ```sql
   SELECT id, command, status, result FROM commands
   WHERE device_id=14 ORDER BY id DESC LIMIT 5;
   ```
   Expected: the newest RING row has `status='done'` and
   `result='ringing'`, and the phone audibly plays the alarm. If it instead
   shows `status='failed'` with an asset/`rootBundle`/`DeviceFileSource` load
   error, re-check step 2/3 (the `alarm_path` pref must be set before the RING
   fires — confirm `SharedPreferences` key `alarm_path` is populated on the
   device). Send a LOCK and a WIPE and confirm each acks with
   `status='failed'` and result `Device lock requires Device Administrator —
   not yet implemented` / `Device wipe requires Device Administrator — not yet
   implemented` (clean "not implemented" instead of a `MissingPluginException`
   crash). Confirm a PHOTO still acks `done`.

---

## Out of scope (do not implement in this task)

- Writing a native `MainActivity.kt` `traceit/admin` `MethodCallHandler` for
  real lock/wipe (the brief stubs these at the Dart layer).
- Changing the `command.php` `UPDATE` statement (brief says keep as-is).
- Adding `WidgetsFlutterBinding.ensureInitialized()` /
  `BackgroundIsolateBinaryMessenger` to the background isolate (the
  device-file approach in step 2 supersedes that; not needed here).
- Any pubspec dependency additions/removals.

## Notes for the implementer

- `runApp` must still happen; `_copyAlarmAsset()` is `await`ed before it but
  cannot hang because every operation is bounded and all failures are caught.
  If you prefer zero startup latency you may fire-and-forget
  (`_copyAlarmAsset();` without `await`), but `await` is the straightforward
  reading of "call before runApp" and guarantees `alarm_path` is set before the
  first poll — the `_handleRing` fallback covers the rare race either way.
- The `flutter/services.dart` import removal in `command_handler.dart` is
  safe ONLY because both `MethodChannel` usages (`_handleLock`, `_handleWipe`)
  are removed in the same edit. Do not remove it without doing both.
- Do not push or commit unless asked; this is a local fix in the worktree.
