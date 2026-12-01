# Verification — Fix RING command (iteration 1)

Iteration: **first** — `.agents/tasks/fix-ring-command/review.json` does not exist,
so this is the initial implementation of the plan in `plan.md`.

## Files changed and exact changes

### 1. `flutter_app/lib/main.dart`
- **Imports added**: `dart:io` (for `File`), `package:path_provider/path_provider.dart`
  (for `getApplicationDocumentsDirectory`), `package:shared_preferences/shared_preferences.dart`
  (for `SharedPreferences`). `package:flutter/services.dart` was already imported
  (used by `SystemChrome`) and provides `rootBundle`, so it was NOT re-added.
- **`main()`**: `main` was already `async`. Added `await _copyAlarmAsset();` immediately
  before `runApp(const TraceItApp());`.
- **New top-level `_copyAlarmAsset()`**: wrapped entirely in `try/catch` that swallows
  all errors silently so it can never block or crash startup. It
  1. gets the documents dir via `getApplicationDocumentsDirectory()`,
  2. computes `'${dir.path}/alarm.wav'`,
  3. only if that file does not already exist, loads the asset via
     `rootBundle.load('assets/mixkit-classic-alarm-995.wav')` and writes its bytes
     with `file.writeAsBytes(data.buffer.asUint8List())`,
  4. persists the full path string to SharedPreferences key `alarm_path`.
- `TraceItApp` is untouched.

### 2. `flutter_app/lib/services/command_handler.dart`
- **Imports**: added `package:shared_preferences/shared_preferences.dart`; removed
  `package:flutter/services.dart` (was only used for the now-removed `MethodChannel`
  LOCK/WIPE calls) and the pre-existing-unused `package:path_provider/path_provider.dart`.
  `dart:io` (used by `_handlePhoto` via `File`), `dart:async` (`Timer`), `dart:convert`
  (`base64Encode`) are kept.
- **`_handleRing`**: replaced the single `await _player!.play(AssetSource('mixkit-classic-alarm-995.wav'));`
  with logic that reads SharedPreferences key `alarm_path`; if non-empty plays
  `DeviceFileSource(alarmPath)`, otherwise falls back to `AssetSource('mixkit-classic-alarm-995.wav')`.
  `Source`/`DeviceFileSource`/`AssetSource` come from the already-imported
  `package:audioplayers/audioplayers.dart`. The rest of `_handleRing` (stop/dispose
  prior player, `setVolume(1.0)`, `setReleaseMode(ReleaseMode.loop)`, the 60s auto-stop
  `Timer`, the `ok:true,result:'ringing'` / `ok:false,result:'ring failed: $e'` acks) is identical.
- **`_handleLock`**: replaced the `MethodChannel('traceit/admin').invokeMethod('lockNow')`
  body (and its try/catch) with a single
  `await ApiService.ack(serverUrl:, commandId:, ok: false, result: 'Device lock requires Device Administrator — not yet implemented');`
  then returns.
- **`_handleWipe`**: same pattern with result `'Device wipe requires Device Administrator — not yet implemented'`.
- `execute`, `_handlePhoto`, and the switch are unchanged. The `ApiService.ack`
  signature used (`{required String serverUrl, required int commandId, required bool ok, String result = 'done', String? imageBase64}`)
  matches the existing definition in `flutter_app/lib/services/api_service.dart`.

### 3. `api/command.php`
- Changed ONLY the `SELECT` query `WHERE` clause. The `UPDATE ... SET status='sent'`
  and both `json_out(...)` calls are byte-for-byte unchanged.
- Old WHERE: `WHERE device_id=$did AND status='pending'`
- New WHERE: `WHERE device_id=$did AND (status='pending' OR (status='sent' AND updated_at < NOW() - INTERVAL 90 SECOND))`
- `$did` is `(int)`-cast before interpolation, so the interpolated `device_id=$did` stays
  injection-safe; the new clause introduces no user input, so no extra escaping is needed.
  Parentheses are balanced; the statement is syntactically valid MySQL.

## What was run (commands + exit status)

- **`flutter pub get`** (in `flutter_app`) — **exit code 0**. Output ended with
  `Got dependencies!` then `EXITCODE=0`. `shared_preferences 2.5.5`, `path_provider`,
  and `audioplayers` all resolved (no missing-dependency errors). (Captured in `pub_get.log`.)
- **`flutter analyze --no-pub lib/main.dart lib/services/command_handler.dart`**
  (in `flutter_app`) — **exit code 1**, but all 4 reported issues are pre-existing and
  unrelated to this task (see below). `command_handler.dart` produced **0 issues**.
  (Captured in `analyze3.log`.)

## Results / analysis of the analyzer output

The 4 analyzer issues, all in `main.dart`, are:
1. `error - Target of URI doesn't exist: 'screens/splash_screen.dart'` (main.dart:9)
2. `error - Target of URI doesn't exist: 'theme.dart'` (main.dart:11)
3. `error - Undefined name 'traceTheme'` (main.dart:51)
4. `error - The name 'SplashScreen' isn't a class` (main.dart:52)

These are **pre-existing and unrelated** to this task:
- `import 'screens/splash_screen.dart';` and `import 'theme.dart';` were already present
  in `main.dart` before any edit in this task (confirmed against the original file read
  before editing). Neither file exists anywhere in the worktree — a recursive listing of
  `flutter_app/lib` shows only: `main.dart`, `screens/home_screen.dart`,
  `screens/setup_screen.dart`, `services/api_service.dart`, `services/background_service.dart`,
  `services/command_handler.dart`. So `splash_screen.dart` and `theme.dart` were already
  missing before this task began.
- They are out of scope: resolving them would require creating those files or changing the
  app's entry/navigation, which is a product decision beyond the RING-command fix.
  Per the task brief, pre-existing unrelated analyzer warnings/errors are non-blocking.
- None of the 4 issues reference any symbol added by this task.

My task-specific additions produced **no new analyzer issues**:
- `command_handler.dart`: clean (0 issues) — `SharedPreferences`, `DeviceFileSource`,
  `Source`, `AssetSource`, `AudioPlayer`, `ReleaseMode`, `Timer`, `File`, `base64Encode`,
  and `ApiService.ack` all resolved; no `unused_import` for the two removed imports
  (`flutter/services.dart`, `path_provider`), confirming both were safe to remove.
- `main.dart`: the added imports (`dart:io`, `path_provider`, `shared_preferences`) and
  usages (`rootBundle`, `File`, `getApplicationDocumentsDirectory`, `SharedPreferences`)
  produced no `uri_does_not_exist` / `undefined_identifier` / `unused_import` errors.

## SQL correctness

The modified `SELECT`:
```sql
SELECT id, command, payload FROM commands
WHERE device_id=$did
  AND (status='pending' OR (status='sent' AND updated_at < NOW() - INTERVAL 90 SECOND))
ORDER BY id ASC LIMIT 1;
```
- Syntactically valid MySQL (balanced parentheses; `NOW() - INTERVAL 90 SECOND` is
  standard; `INTERVAL 90 SECOND` is valid).
- Selects `pending` rows (always) plus `sent` rows whose 90-second lease has expired,
  so dropped/expired `sent` commands are re-delivered on the next poll while a fresh
  `sent` row is protected from double-delivery within its 90s lease.
- `$did` is `(int)`-cast, so interpolation is injection-safe; the added clause contains
  no user input.

## Git

`git -C c:\xampp\htdocs\TRACEIT rev-parse --is-inside-work-tree` reported
`fatal: not a git repository (or any of the parent directories): .git`. Per the task
instructions, the commit was skipped and the file edits were left in place.

## Out of scope / notes for the caller

- `flutter build` / `flutter run` were intentionally NOT run, per instructions — the
  user connects their phone and runs it themselves.
- Pre-existing project issue (not caused by this task, not fixed here):
  `flutter_app/lib/screens/splash_screen.dart` and `flutter_app/lib/theme.dart` are
  referenced by `main.dart` but do not exist in the worktree, so the app will not
  compile until they are present (or the imports are changed). This predates the
  RING-command work and is surfaced here for awareness only.
