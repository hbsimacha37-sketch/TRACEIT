# Investigation Report — RING command never executes on the Flutter app

## Summary (key finding)

The RING command **is** being delivered to the phone and `_handleRing` **is** running, but it throws an exception and never plays. The decisive evidence is in the database `commands` table — every recent RING for the active device (id 14, last_seen 2026-10-21 11:54:46) ended in `status='failed'` with this exact result:

```
ring failed: MissingPluginException(No implementation found for method ring on channel traceit/admin)
```

That error string does **not** match the `command_handler.dart` source on disk. The current source's `_handleRing` uses `audioplayers` (`AssetSource('mixkit-classic-alarm-995.wav')`) and never touches a `traceit/admin` channel. The `traceit/admin` `MethodChannel` is used only by `_handleLock` (`lockNow`) and `_handleWipe` (`wipeData`).

**Conclusion: the app installed on the phone is a stale/old build.** The old `_handleRing` called `MethodChannel('traceit/admin').invokeMethod('ring')`, and there is **no native handler** for that channel anywhere in the Android side (the only Kotlin/Java file is `GeneratedPluginRegistrant.java`; no custom `MainActivity` registers a `traceit/admin` `MethodCallHandler`). So the call throws `MissingPluginException`, the catch block acks `ok=false`, the alarm never plays, and the command is marked `failed`.

The `command_handler.dart` source has since been rewritten (RING → audioplayers, PHOTO → real camera capture, imports fixed to `api_service.dart`), but that new build has **not been installed** on the device. The same staleness is visible for PHOTO: the DB shows `result='photo not yet implemented'` (id 20, 2026-10-21), while the current source has a full `_handlePhoto` implementation.

So the immediate fix is to rebuild and reinstall the app. Two follow-on risks remain after rebuild (see Recommendations): the new RING code loads the asset via `rootBundle` inside the background isolate (unreliable), and `LOCK`/`WIPE` will still hit the unimplemented `traceit/admin` channel.

---

## Evidence

### 1. The call path is correct and IS being invoked

`background_service.dart` → `_doPingAndPoll` polls then dispatches:

```dart
final cmd = await ApiService.pollCommand(serverUrl: serverUrl, deviceUid: deviceUid);
if (cmd != null) {
  await CommandHandler.execute(
    serverUrl: serverUrl,
    command:   cmd['command'] as String,
    commandId: (cmd['command_id'] as num).toInt(),
    payload:   cmd['payload'] as String?,
  );
}
```

`CommandHandler.execute` signature (`command_handler.dart`) matches exactly: `{required String serverUrl, required String command, required int commandId, String? payload}`. The switch matches `'RING'` → `_handleRing(serverUrl, commandId)`. **The DB proves this path runs**: commands 18/19/21/22 went `pending → sent → failed` (updated_at > created_at), meaning the phone picked them up (status→sent in `command.php`) and acked (status→failed in `ack.php`).

### 2. The asset name matches (not the bug)

`pubspec.yaml` declares:
```yaml
  assets:
    - assets/mixkit-classic-alarm-995.wav
```
`AssetSource('mixkit-classic-alarm-995.wav')` + audioplayers' `AudioCache` default prefix `'assets/'` resolves to `assets/mixkit-classic-alarm-995.wav` — an exact match. The file exists physically at `flutter_app/assets/mixkit-classic-alarm-995.wav`. So the asset name/path is correct.

### 3. Database evidence (decisive)

Query: `SELECT id, device_id, command, status, LEFT(result,200), created_at, updated_at FROM commands ORDER BY id DESC LIMIT 30;`

```
| id | device_id | command | status  | result                                                        | created_at          | updated_at          |
| 22 | 14        | RING    | failed  | ring failed: MissingPluginException(... method ring on channel traceit/admin) | 2026-10-21 11:44:58 | 2026-10-21 11:45:50 |
| 21 | 14        | RING    | failed  | ring failed: MissingPluginException(... method ring on channel traceit/admin) | 2026-10-21 11:36:06 | 2026-10-21 11:36:48 |
| 20 | 14        | PHOTO   | failed  | photo not yet implemented                                     | 2026-10-21 11:20:05 | 2026-10-21 11:20:48 |
| 19 | 14        | RING    | failed  | ring failed: MissingPluginException(... method ring on channel traceit/admin) | 2026-10-21 11:19:10 | 2026-10-21 11:48 |
| 18 | 14        | RING    | failed  | ring failed: MissingPluginException(... method ring on channel traceit/admin) | 2026-10-21 10:44:05 | 2026-10-21 10:44:41 |
| 10 | 7         | RING    | failed  | ring failed: MissingPluginException(... method ring on channel traceit/admin) | 2026-09-27 22:28:37 | 2026-09-27 23:02:42 |
... (same error for all failed RINGs since 2026-09-23)
```

- Device 14 = active phone (`device_uid=007476ae-d81e-4bca-995f-9ddc62c4f18f`, `device_name='vivo vivo Y66i A'`, `last_seen=2026-10-21 11:54:46`).
- The `result` text references `traceit/admin` channel method `ring` — which does **not** exist in the current source. → installed binary ≠ source on disk.
- PHOTO id 20 result `'photo not yet implemented'` — also an old string; current source implements PHOTO fully. → corroborates staleness.

### 4. No native `traceit/admin` handler exists

Grep across `flutter_app/android/**/*` for `traceit|MethodChannel|setMethodCallHandler|invokeMethod` → **no matches**. The only Android source file is `android/app/src/main/AndroidManifest...` sibling `java/io/flutter/plugins/GeneratedPluginRegistrant.java` (auto-generated plugin registrant). There is no custom `MainActivity` registering a `MethodChannel('traceit/admin')` handler. Therefore any `traceit/admin` `invokeMethod` (old `ring`, and current `lockNow`/`wipeData`) throws `MissingPluginException`.

### 5. The new RING code loads assets via rootBundle (risk after rebuild)

audioplayers `AssetSource` resolves through `AudioCache.fetchToMemory`, whose source (`bluefireteam/audioplayers` `audio_cache.dart`) does:

```dart
@visibleForTesting
Future<ByteData> loadAsset(String path) => rootBundle.load(path);
...
final byteData = await loadAsset('$prefix$fileName');   // 'assets/mixkit-classic-alarm-995.wav'
```

So `AssetSource` needs `rootBundle`. In `background_service.dart`, `_onStart` (the Android background entry point) calls only:

```dart
DartPluginRegistrant.ensureInitialized();
```

It does **not** call `WidgetsFlutterBinding.ensureInitialized()` (only the iOS `_onIosBackground` does), nor `BackgroundIsolateBinaryMessenger.ensureInitialized(RootIsolateToken.instance!)`. `rootBundle` access from a spawned isolate is unreliable (Flutter issues flutter/flutter#96895, #61480). The installed app never reaches this code (it dies at `traceit/admin` first), so this is unverified for the current source — but it is the prime suspect if RING still fails after a clean rebuild.

### 6. Race condition in command.php (latent, not the current cause)

`command.php` atomically returns the oldest `status='pending'` row and immediately sets it to `'sent'`:

```php
$row = $conn->query("SELECT ... WHERE device_id=$did AND status='pending' ORDER BY id ASC LIMIT 1")->fetch_assoc();
if ($row) {
    $conn->query("UPDATE commands SET status='sent' WHERE id=" . (int)$row['id']);
    json_out([...]);
}
```

The poll query only selects `status='pending'`. So if a client picks up a command but never acks (crash, network loss during `ack.php`), the row stays `'sent'` **forever** and is never re-delivered. DB check confirms **no** rows are currently stuck in `'sent'` (ack has been reliable for device 14), so this has not bitten yet — but it is a real latent bug: a RING that fails to ack is permanently lost, not retried.

### 7. Server-side ack loop works

`ack.php` updates `status` to `'done'`/`'failed'` and writes the result; for PHOTO it saves `uploads/photo_$cid.jpg`. This is consistent with the `failed` rows observed.

---

## Answers to the specific questions

1. **Does the background service call `CommandHandler.execute()` when a command arrives?** Yes. Path `_doPingAndPoll → pollCommand → CommandHandler.execute → _handleRing` is correct and is provably invoked (DB shows pending→sent→failed with ack results).

2. **Does `_handleRing` use `AssetSource('mixkit-classic-alarm-995.wav')` and does it match pubspec?** In the **current source**, yes, and the name matches exactly (AudioCache prefix `assets/` + `mixkit-classic-alarm-995.wav` = the pubspec entry). Not the bug. Note: the **installed** build does not use this code at all.

3. **Does the background isolate have access to Flutter assets, and is `DartPluginRegistrant.ensureInitialized()` called?** `DartPluginRegistrant.ensureInitialized()` IS called in `_onStart` before `CommandHandler` runs, but that only registers plugin platform channels — it does **not** set up `rootBundle`. `_onStart` does not call `WidgetsFlutterBinding.ensureInitialized()`. Since audioplayers `AssetSource` requires `rootBundle`, the new RING code's asset access in the background isolate is **unverified/risky**. (Not the current cause — the stale build fails earlier at `traceit/admin`.)

4. **Does `CommandHandler.execute()` signature match the call?** Yes — exact match of named params `serverUrl`, `command`, `commandId`, `payload` and their types.

5. **command.php race / stuck `sent`?** Yes: status goes `pending→sent` on pickup; if ack never returns, the command is stuck in `sent` and never re-delivered (poll selects only `pending`). No stuck `sent` rows currently, but the design loses un-acked commands.

6. **Was `command_handler.dart` rewritten / are there import errors?** Yes, it was rewritten. Current source imports `'api_service.dart'` correctly; grep finds **no** stale `import 'api.dart'` anywhere in `lib`. The DB proves the installed build predates the rewrite (it still uses the old `traceit/admin` `ring` approach and the old `'photo not yet implemented'` string). No build was available to check via git (this is not a git repo), but the source/binary mismatch is conclusive.

7. **Does `background_service.dart` import and call `command_handler.dart` correctly?** Yes — `import 'command_handler.dart';` and `CommandHandler.execute(serverUrl:, command:, commandId:, payload:)` with correct names/types.

---

## Conclusions

- **Root cause (current):** The phone is running a **stale build**. Its `_handleRing` invokes `MethodChannel('traceit/admin').invokeMethod('ring')`, which has no native implementation → `MissingPluginException` → alarm never plays → ack `failed`. The on-disk source was already rewritten to use `audioplayers`, but the new APK was never installed.
- **Forward risk A (after rebuild, RING):** New `_handleRing` uses `AssetSource` (= `rootBundle`) inside the `flutter_background_service` isolate, which only calls `DartPluginRegistrant.ensureInitialized()`. May fail to load the asset. Needs verification; if it fails, switch to a device-file source.
- **Forward risk B (LOCK/WIPE):** `_handleLock`/`_handleWipe` still use `MethodChannel('traceit/admin')` with `lockNow`/`wipeData`, and there is **no** native handler. These will also throw `MissingPluginException` after rebuild.
- **Latent (server):** `command.php` loses any command whose ack never returns (stuck `sent`, never retried).

---

## Recommendations (implement nothing — for the next step)

1. **Rebuild + reinstall the app** so the on-disk `command_handler.dart` (audioplayers RING, real PHOTO) actually runs on the device:
   - `cd flutter_app && flutter clean && flutter pub get && flutter run` (debug, fastest to test) or `flutter build apk --debug` then install.
   - Send a RING from the dashboard and check the `commands` table: `SELECT id,command,status,result FROM commands WHERE device_id=14 ORDER BY id DESC LIMIT 5;`
     - If `status='done'` and the phone audibly rings → fixed.
     - If `status='failed'` with an asset/`rootBundle`/load error → see recommendation 2.
     - If `status='sent'` → the phone never acked (ack path / isolate died) → see recommendation 4.

2. **Make RING robust in the background isolate.** Don't rely on `AssetSource` (= `rootBundle`) from the background isolate. Preferred: at app startup (main isolate, where `rootBundle` works), copy `assets/mixkit-classic-alarm-995.wav` to the app documents directory (via `path_provider` `getApplicationDocumentsDirectory()`), persist the path in `SharedPreferences`, and in `_handleRing` play `DeviceFileSource(path)` instead of `AssetSource(...)`. Alternative: load the bytes in the main isolate and pass them to the background via `service.invoke('play_alarm', {...})`, then use `BytesSource`. As a quick test only, you can also try adding `WidgetsFlutterBinding.ensureInitialized();` before `DartPluginRegistrant.ensureInitialized();` in `_onStart`, but the device-file approach is the reliable fix.

3. **Implement or stub the `traceit/admin` native channel** (for LOCK/WIPE), otherwise they fail with `MissingPluginException`. Add a `MethodChannel('traceit/admin')` + `setMethodCallHandler` in a custom `MainActivity.kt` (the project currently has none), handling `lockNow`/`wipeData` via Device Admin APIs. If device lock/wipe is out of scope for now, have the Dart handlers ack `ok=false, result='lock not implemented'` instead of throwing, so the dashboard shows a clean "not implemented" rather than a plugin crash.

4. **Fix the `command.php` retry gap** so a command that is picked up but never acked is not lost. Simplest safe option: also re-deliver stale `sent` rows, e.g. change the poll to select rows that are `pending` OR (`sent` and older than a lease, e.g. 90s), then re-mark them `sent` with `updated_at=NOW()`. This makes un-acked commands retryable without duplicate delivery within the lease window.

5. **Caveat to verify on the device:** the phone is a `vivo vivo Y66i A`. vivo's iManager aggressively kills/restricts background work. The 60s polling currently survives (foreground service + wake lock), but background *media playback* for an alarm could still be throttled. After the fix, test with the screen off and confirm the alarm is audible; if not, also play the alarm via a high-priority notification sound or `AndroidNotificationDetails` with `sound` as a fallback that doesn't depend on the media stream.

---

## Files referenced

- `flutter_app/lib/services/background_service.dart` — `_onStart` (line ~64), `_doPingAndPoll` (poll + dispatch).
- `flutter_app/lib/services/command_handler.dart` — `execute` switch, `_handleRing` (audioplayers), `_handleLock`/`_handleWipe` (`traceit/admin`), `_handlePhoto`.
- `flutter_app/lib/services/api_service.dart` — `pollCommand`, `ack`.
- `flutter_app/pubspec.yaml` — `audioplayers: ^6.0.0`, asset `assets/mixkit-classic-alarm-995.wav`.
- `flutter_app/android/app/src/main/AndroidManifest.xml` — permissions, `foregroundServiceType="location|camera"`.
- `flutter_app/android/app/src/main/.../GeneratedPluginRegistrant.java` — only native source; no `traceit/admin` handler.
- `flutter_app/lib/main.dart` — `initBackgroundService()` called.
- `api/command.php`, `api/ack.php`, `api/send_command.php` — server lifecycle (pending→sent→done/failed).
- `install.php` — `commands.status` ENUM(`pending`,`sent`,`done`,`failed`).
- DB `commands` table — decisive failure evidence (`MissingPluginException ... traceit/admin`).
