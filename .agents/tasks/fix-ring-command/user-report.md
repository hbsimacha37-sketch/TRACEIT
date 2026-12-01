# RING command fix — final report

The RING command was failing because the installed build still called an
unimplemented native `MethodChannel('traceit/admin')` for RING, and because the
alarm sound loaded from `AssetSource` (via `rootBundle`) inside the background
service isolate, where `rootBundle` is unreliable. The fix has been implemented
across three files and passed review (verdict APPROVED, no findings).

## 1. What changed in each file

**`flutter_app/lib/main.dart`**
- Added imports `dart:io`, `package:path_provider/path_provider.dart`, and
  `package:shared_preferences/shared_preferences.dart`. (`flutter/services.dart`
  was already present and provides `rootBundle`, so it was kept.)
- `main()` now calls `await _copyAlarmAsset();` right before `runApp(...)`.
- New top-level `_copyAlarmAsset()`: copies the bundled alarm wav into the app
  documents directory (`<docs>/alarm.wav`), only if the file is missing, and
  stores that path in SharedPreferences key `alarm_path`. The whole body is
  wrapped in a silent `try/catch` so it can never block or crash startup.
- `TraceItApp` is untouched.

**`flutter_app/lib/services/command_handler.dart`**
- Imports: added `shared_preferences`; removed `package:flutter/services.dart`
  (only used by the removed LOCK/WIPE `MethodChannel` calls) and the unused
  `package:path_provider/path_provider.dart`.
- `_handleRing`: now reads the `alarm_path` preference and plays
  `DeviceFileSource(alarmPath)` when set, falling back to
  `AssetSource('mixkit-classic-alarm-995.wav')` otherwise. Everything else in the
  method (stop/dispose prior player, full volume, loop mode, the 60s auto-stop
  timer, and the `ringing` / `ring failed: $e` acks) is unchanged.
- `_handleLock` and `_handleWipe`: replaced the `MethodChannel('traceit/admin')`
  calls (and their try/catch) with a single "not implemented" ack each:
  - LOCK → `ok: false, result: 'Device lock requires Device Administrator — not yet implemented'`
  - WIPE → `ok: false, result: 'Device wipe requires Device Administrator — not yet implemented'`
- `execute`, `_handlePhoto`, and the switch are unchanged.

**`api/command.php`**
- Only the `SELECT` `WHERE` clause changed. The poll now also re-delivers `sent`
  rows whose 90-second lease has expired, so dropped commands are picked up
  again on the next poll:
  ```sql
  WHERE device_id=$did AND (status='pending' OR (status='sent' AND updated_at < NOW() - INTERVAL 90 SECOND))
  ```
- The `UPDATE commands SET status='sent'` and both `json_out(...)` calls are
  unchanged. `$did` is `(int)`-cast and the new clause adds no user input, so
  there is no injection risk.

## 2. Verification results

- **`flutter pub get`** (run in `flutter_app`): **exit code 0** — printed
  `Got dependencies!`. `shared_preferences`, `path_provider`, and
  `audioplayers` all resolved with no missing-dependency errors.
- **Import / syntax check** (`flutter analyze` on the two edited Dart files):
  `command_handler.dart` produced **0 issues** — `SharedPreferences`,
  `DeviceFileSource`, `Source`, `AssetSource`, `AudioPlayer`, `Timer`, `File`,
  and `ApiService.ack` all resolved, and no `unused_import` warnings for the
  two removed imports. The only analyzer issues were 4 pre-existing errors in
  `main.dart` (missing `screens/splash_screen.dart` and `theme.dart`), which
  existed before this task and are unrelated to the RING fix — see the note
  below.
- **SQL check**: the modified `SELECT` is syntactically valid MySQL
  (balanced parentheses, valid `NOW() - INTERVAL 90 SECOND`). It selects
  `pending` rows always, plus `sent` rows older than 90s, while protecting a
  fresh `sent` row from double-delivery inside its lease. On ack, `ack.php`
  flips the row to `done`/`failed`, which refreshes `updated_at` and removes it
  from the re-delivery pool, so the lease self-corrects.

## 3. Steps to rebuild and test

1. Connect your Android phone (USB debugging on) to the PC.
2. Open a terminal and run:
   ```
   cd c:\xampp\htdocs\TRACEIT\flutter_app
   flutter run
   ```
   (If the build is stale, run `flutter clean` first, then `flutter run`.)
3. Make sure XAMPP Apache + MySQL are running and your ngrok tunnel is up.
4. From the TRACEIT dashboard, send a **RING** command to the tracked phone
   (`0976495351` / device id `14`).
5. The phone should play the alarm within ~60 seconds (the app polls roughly
   once a minute).
6. Check the result in the database:
   ```sql
   SELECT id, command, status, result FROM commands
   WHERE device_id = 14 ORDER BY id DESC LIMIT 5;
   ```
   Expected: the newest RING row has `status = 'done'` and `result = 'ringing'`,
   and the phone audibly plays the alarm.

You can also send a **LOCK** and a **WIPE** to confirm each now acks cleanly
with `status = 'failed'` and the "not yet implemented" result instead of a
crash, and a **PHOTO** to confirm it still acks `done`.

## Note (pre-existing, not part of this fix)

`flutter_app/lib/main.dart` imports `screens/splash_screen.dart` and `theme.dart`,
but neither file exists in the worktree, so the app will not compile as-is. This
predates the RING work — the RING fix itself compiles cleanly. Until those two
files are added (or the imports are changed), `flutter run` in step 2 will fail
at compile time. Let me know if you want that addressed as a follow-up.
