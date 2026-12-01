# Review — Fix RING command (iteration 1)

Reviewed the three changed files against `plan.md` and the recorded evidence in
`verification.md`. No build/analyze/pub-get was re-run (brief forbids it; pub get
already ran and its result is recorded in `verification.md`).

## Evidence

### `flutter_app/lib/main.dart`
- Imports match the plan exactly: added `dart:io`, `package:path_provider/path_provider.dart`,
  `package:shared_preferences/shared_preferences.dart`; `package:flutter/services.dart`
  kept (already present, provides `rootBundle`).
- `main()` is `async`; `await _copyAlarmAsset();` runs immediately before
  `runApp(const TraceItApp());` — satisfies "called before runApp".
- `_copyAlarmAsset()`:
  - Whole body wrapped in `try { ... } catch (_) { /* silent */ }` — cannot block/crash startup.
  - `getApplicationDocumentsDirectory()` → `'${dir.path}/alarm.wav'`.
  - Copies only if `!file.existsSync()`: `rootBundle.load('assets/mixkit-classic-alarm-995.wav')`
    then `file.writeAsBytes(data.buffer.asUint8List())`.
  - `prefs.setString('alarm_path', targetPath)` runs **after** the file write and is inside
    the try, so `alarm_path` is set only when the file actually exists (no stale path to a
    missing file); on any failure the key stays unset and `_handleRing` falls back to
    `AssetSource`.
  - `TraceItApp` untouched.
- Meets requirement: copies asset to documents dir, stores path in SharedPreferences key
  `alarm_path`, under try/catch, called before runApp.

### `flutter_app/lib/services/command_handler.dart`
- Imports match the plan: added `shared_preferences`; removed `package:flutter/services.dart`
  and `package:path_provider/path_provider.dart`. Grep confirms no remaining
  `MethodChannel`/`traceit/admin` reference in this file, so the `flutter/services.dart`
  removal is safe (no undefined name). The recorded analyze reports 0 issues for this file,
  consistent with `SharedPreferences`, `Source`, `DeviceFileSource`, `AssetSource`, and
  `ApiService.ack` all resolving and no `unused_import`.
- `_handleRing`: reads `prefs.getString('alarm_path') ?? ''`; if non-empty plays
  `DeviceFileSource(alarmPath)`, else `AssetSource('mixkit-classic-alarm-995.wav')` via a
  `Source source = ...` then `await _player!.play(source)`. Rest of the method is identical
  to before: stop/dispose prior player, `setVolume(1.0)`, `setReleaseMode(ReleaseMode.loop)`,
  the 60s auto-stop `Timer`, and the `ok:true,result:'ringing'` / `ok:false,result:'ring failed: $e'`
  acks. Meets requirement.
- `_handleLock` / `_handleWipe`: bodies replaced with a single `ApiService.ack(...)`,
  `ok: false`, result strings exactly match the plan:
  - `'Device lock requires Device Administrator — not yet implemented'`
  - `'Device wipe requires Device Administrator — not yet implemented'`
  (em-dash matches plan). No `MethodChannel`, no `try/catch`. The `ack` call signature
  (`{required String serverUrl, required int commandId, required bool ok, String result = 'done', String? imageBase64}`)
  matches `api_service.dart`. `execute` switch and `_handlePhoto` unchanged. Meets requirement.

### `api/command.php`
- Only the `SELECT` WHERE clause changed:
  `WHERE device_id=$did AND (status='pending' OR (status='sent' AND updated_at < NOW() - INTERVAL 90 SECOND))`.
  Parentheses balanced; `NOW() - INTERVAL 90 SECOND` is valid MySQL; `$did` is `(int)`-cast and
  the new clause adds no user input, so no injection.
- `UPDATE commands SET status='sent' WHERE id=" . (int)$row['id']` and both `json_out(...)`
  calls are byte-for-byte unchanged.
- Consequence of the re-delivery clause verified against the unchanged caller `api/ack.php`:
  on ack it sets `status` to `done`/`failed` (a real value change), so `updated_at` refreshes
  and the row leaves the re-delivery pool — the lease is self-correcting as the plan states.
  Re-delivery repeats only until the phone acks (approved trade-off; brief mandates keeping
  the UPDATE as-is). No data loss; no new user input.

### pub get
- `verification.md` records `flutter pub get` (in `flutter_app`) exit code 0 with
  `Got dependencies!` / `EXITCODE=0`, and `shared_preferences`, `path_provider`,
  `audioplayers` all resolved. This is the recorded evidence the brief directed me to read.

## Out-of-scope context (not a blocker)
- `flutter_app/lib/main.dart` imports `screens/splash_screen.dart` and `theme.dart`, which do
  not exist in the worktree, so the app does not compile. The plan and `verification.md`
  confirm both imports predate this task; neither file is referenced by any symbol added
  here, and resolving them is a separate product decision. Per the brief, pre-existing
  problems unrelated to the change are out of scope.
- `pub_get.log` / `analyze3.log` referenced in `verification.md` are not present on disk, but
  the substantive results (exit 0; command_handler.dart clean; main.dart's 4 errors are
  pre-existing) are recorded in `verification.md`, which the brief designated as the evidence
  to read. Required verification is therefore present.

## Verdict
No reachable correctness, security, or data failures are introduced by these changes. All
required code-level checks pass and pub get is recorded as exit 0. The pre-existing
non-compilation from missing `splash_screen.dart`/`theme.dart` is out of scope.

APPROVED.
