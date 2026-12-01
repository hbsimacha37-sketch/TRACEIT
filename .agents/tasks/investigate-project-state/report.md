# TRACEIT Project State Investigation — Report

**Scope:** Read-only investigation of the TRACEIT Flutter project across two locations plus the PHP backend. No code was changed.

**Two locations:**
- **Workspace (active):** `c:\xampp\htdocs\TRACEIT\flutter_app\`
- **Download (reference):** `C:\Users\user\Downloads\trace_it\`

---

## Summary (answers first)

1. **APK size "discrepancy" is not real — it's a unit misread.** The APK is `107,270,067 bytes` = **102.3 MiB**. The ADB push line printed *bytes* (`107270067 bytes in 7.101s`); the phone's "102 MB" is the correct MiB value. They agree. No investigation needed beyond that.

2. **The two projects are NOT in sync — they have badly diverged.** Every key file differs. They are effectively two different generations of the app. The **workspace is the active, more-functional version** (it is what builds and runs; it is ngrok-aware and has the photo upload plumbing). The **download is a parallel re-scaffold** with newer dependency versions but *less* complete business logic — its `api.dart` would actually break against the current ngrok tunnel. Treat the download as a stale reference, not the source of truth.

3. **Android folder is mostly harmonious, with one leftover.** The `app/src/main/java/` folder still exists (a v1-embedding leftover, `GeneratedPluginRegistrant.java`) and should be deleted. Everything else (kotlin receivers, `.gradle.kts` files, gradle 9.3.1, mipmaps, `device_admin.xml`, v2 embedding manifest) is correct.

4. **No PowerShell "directory mess" at the root.** No stale `build/`, `.dart_tool`, `pubspec.lock`, or `pubspec.yaml` leaked to `c:\xampp\htdocs\TRACEIT\` (root) or `C:\Users\user\build`. The multi-window PowerShell usage did not corrupt the project layout. The only non-app folder is `flutter_snippets\` (see #6).

5. **Server side has one real gap and one half-built feature.** `api/photo_result.php` is **missing** (the dashboard polls it). `uploads/` is absent but `ack.php` auto-creates it, so that is not a hard blocker. `install.php` is gone. `command.php` **has** the expired-lease fix. The PHOTO feature is **non-functional end-to-end** because the client's `_photo()` is a stub.

6. **`flutter_snippets\` holds two standalone reference snippets** (`register.dart`, `ping.dart`) that are **not imported by the app**. Leftover reference code, not used anywhere.

---

## 1. APK size discrepancy

**Evidence**
```
APK: c:\xampp\htdocs\TRACEIT\flutter_app\build\app\outputs\flutter-apk\app-debug.apk
Size (bytes): 107,270,067
Size (MiB):   102.3
Last Modified: 10/21/2026 19:49:19
```
ADB push output (user message #9): `build\app\outputs\flutter-apk\app... MB/s (107270067 bytes in 7.101s)`.

**Conclusion:** ADB reports the transfer size in **bytes**, not MB. `107,270,067 B ÷ 1,048,576 = 102.3 MiB`. The phone showing "102 MB" is the correct, matching value. There is no discrepancy — the "107" was the byte count misread as megabytes.

**Side note (size, not the asked question):** 102 MB is large because it is a **debug** build — debug APKs bundle the Dart VM, debug symbols, and all CPU architectures in one fat APK. A `flutter build apk --release` (or split-per-ABI) would typically land around 15–25 MB and would also install more reliably on the vivo Y66i. The message #8 install failure `Failure [-200]` was bypassed by the manual `adb push` + on-device install, which succeeded.

---

## 2. Are both projects in sync? — NO

**File-level hash comparison (MD5, both projects):**

| File | Result |
|------|--------|
| `pubspec.yaml` | **DIFFER** (workspace 750 B / download 4232 B) |
| `lib/main.dart` | DIFFER (whitespace only — functionally identical) |
| `lib/config.dart` | DIFFER (workspace adds a comment — functionally identical) |
| `lib/theme.dart` | DIFFER (minor) |
| `lib/services/api.dart` | **DIFFER** (workspace 2794 B / download 2128 B) |
| `lib/services/storage.dart` | DIFFER |
| `lib/services/command_handler.dart` | DIFFER |
| `lib/services/background_service.dart` | DIFFER |
| `lib/screens/setup_screen.dart` | **DIFFER** (workspace 8103 B / download 4654 B) |

Every file that matters differs. They are not two copies of the same project.

### 2a. `pubspec.yaml` — different dependency sets

- **Workspace** (`name: traceit`, `sdk: ">=3.0.0 <4.0.0"`): `http ^1.2.1`, `shared_preferences ^2.2.3`, `geolocator ^11.0.0`, `device_info_plus ^10.1.0`, `battery_plus ^6.0.1`, `camera ^0.10.5+9`, `uuid ^4.3.3`, `flutter_background_service ^5.0.5`, `flutter_background_service_android ^6.2.2`, `flutter_local_notifications ^17.2.2`, `flutter_lints ^4.0.0`. **No** `permission_handler`, **no** `flutter_secure_storage`.
- **Download** (`name: trace_it`, `sdk: ^3.13.3`, default `flutter create` boilerplate comments): `http ^1.6.0`, `shared_preferences ^2.5.5`, `flutter_secure_storage ^11.2.0`, `geolocator ^14.0.3`, `flutter_background_service ^5.1.0`, `flutter_background_service_android ^6.3.1`, `permission_handler ^13.0.2`, `device_info_plus ^13.2.0`, `uuid ^4.6.0`, `battery_plus ^7.1.1`, `camera ^0.12.1`, `cupertino_icons ^1.0.8`, `flutter_lints ^6.0.0`. **No** `flutter_local_notifications`.

The download is a fresh `flutter create` re-scaffold with **newer** package versions. This matters for the build warning the user saw (see §7): the download's `device_info_plus ^13.2.0` / `battery_plus ^7.1.1` support Built-in Kotlin; the workspace's older `^10.1.0` / `^6.0.1` apply the Kotlin Gradle Plugin and trigger the deprecation warning.

### 2b. `lib/services/api.dart` — workspace is MORE functional

- **Workspace `Api`** (file `lib/services/api.dart`): sends `ngrok-skip-browser-warning: true` on **every** request (register/ping/poll/ack), `ack()` accepts an `imageBase64` param for PHOTO upload, and has a safe `_decode()` that returns `{'ok': false, ...}` on HTML/non-JSON instead of throwing.
- **Download `Api`** (file `lib/services/api.dart`): **no** `ngrok-skip-browser-warning` header, **no** image support in `ack()`, and uses raw `jsonDecode(r.body)` (throws on the ngrok HTML interstitial page).

**Conclusion:** The download's `api.dart` would actually **break** against the current ngrok tunnel — ngrok serves an HTML "warning" page to non-browser clients without that header, so `register`/`poll`/`ack` would throw. The workspace version is the correct one for the live setup. Do **not** overwrite the workspace's `api.dart` with the download's.

### 2c. `lib/screens/setup_screen.dart` — no Server URL field in either (answers the user's question #2)

Neither version has a "Server URL" textbox — by design. Both read the server URL from the hardcoded `lib/config.dart` (`AppConfig.baseUrl`). The server URL is **not** user-editable at runtime.

- **Workspace** (8103 B, the active one): polished Card UI; fields = Phone, Device Name (optional), TRACE PIN, Confirm PIN, Trusted Numbers (multi-line/comma); inline error box; on success saves `device_name`, restarts the background service, navigates to `HomeScreen`.
- **Download** (4654 B): plain `AppBar`+`Column`; fields = phone, 4-digit PIN, trusted 1, trusted 2 (optional); snackbar errors; navigates to `DashboardScreen`.

So the form the user is looking at (workspace) has no Server URL box **on purpose** — it lives in `config.dart`. If you want to change the server (e.g. a new ngrok URL), you edit `lib/config.dart` and rebuild. That is fine for a debug build, but it means every ngrok restart requires a code change + rebuild.

### 2d. `lib` tree differences

```
WORKSPACE lib/                         DOWNLOAD lib/
  config.dart                            check.php          <- stray PHP file in lib/
  main.dart                              config.dart
  theme.dart                             main.dart
  screens/home_screen.dart               theme.dart
  screens/setup_screen.dart              screens/dashboard_screen.dart   <- download's name for it
  screens/splash_screen.dart             screens/permissions_screen.dart <- download has a perms screen
  services/api.dart                      screens/setup_screen.dart
  services/api_service.dart  <- ORPHAN   screens/splash_screen.dart
  services/background_service.dart       services/api.dart
  services/command_handler.dart          services/background_service.dart
  services/storage.dart                  services/command_handler.dart
                                         services/storage.dart
```

Differences:
- Workspace has `home_screen.dart`; download has `dashboard_screen.dart` (same role, different name).
- Download has `permissions_screen.dart` (uses `permission_handler`, which only the download's pubspec declares).
- **Workspace has an orphan `services/api_service.dart`** (see below).
- **Download has a stray `check.php` inside `lib/`** — a PHP file misplaced in the Dart source tree.

### 2e. Orphan: `lib/services/api_service.dart` (workspace)

`api_service.dart` defines `class ApiService` with a safe `_decodeJson` helper. A workspace-wide search for `api_service` returned **zero** references. The active code path is `import 'api.dart'` → `class Api`, confirmed by `lib/services/background_service.dart` (`_sendLocation` calls `Api.ping`, `_pollCommands` calls `Api.poll` then `CommandHandler.execute`). `api_service.dart` is dead code — an earlier iteration that was superseded by `api.dart`. Recommend deleting it (or, if its safe-decode is wanted, note that `api.dart` already has its own equivalent `_decode`).

### 2f. `main.dart` / `config.dart`

- `main.dart`: functionally identical in both (only whitespace differs). Both call `initBackgroundService()` then `runApp(TraceItApp())` with `SplashScreen` home.
- `config.dart`: both point `baseUrl` at `https://cozily-wired-isolated.ngrok-free.dev/TRACEIT` — matches the ngrok session in user message #7. Functionally identical.

---

## 3. Android folder harmony (`flutter_app\android\`)

| Check | Status |
|-------|--------|
| `app/src/main/java/` (should be deleted — v1 embedding) | **STILL EXISTS — remove** |
| `app/src/main/kotlin/com/traceit/app/` with MainActivity.kt, BootReceiver.kt, TraceAdminReceiver.kt, SmsReceiver.kt | ✓ all 4 present |
| `app/build.gradle.kts` (not `.gradle`) | ✓ present |
| `settings.gradle.kts` (not `.gradle`) | ✓ present |
| `gradle/wrapper/gradle-wrapper.properties` → gradle-9.3.1 | ✓ `gradle-9.3.1-all.zip` |
| mipmap folders in `app/src/main/res/` | ✓ `mipmap-{m,h,xh,xxh,xxxh}dpi` all present, each with `ic_launcher.png` |
| `app/src/main/res/xml/device_admin.xml` | ✓ present |

**The one problem:** `app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java` still exists. This is a v1-embedding generated file. `AndroidManifest.xml` declares `flutterEmbedding = "2"`, so under v2 the plugin registrant is generated into the build output automatically; this hand-maintained Java file is dead. It did **not** block the last build (the build succeeded per user message #8), but it is exactly the v1 leftover the brief flagged and should be deleted (the whole `app/src/main/java/` tree).

**Manifest consistency check (`AndroidManifest.xml`):** v2 embedding; declares the background service (`id.flutter.flutter_background_service.BackgroundService`, foregroundServiceType `location|dataSync`) and three receivers — `.TraceAdminReceiver` (with `@xml/device_admin`), `.SmsReceiver` (SMS_RECEIVED, priority 999), `.BootReceiver` (BOOT_COMPLETED / QUICKBOOT_POWERON). These match the four Kotlin files (MainActivity, BootReceiver, TraceAdminReceiver, SmsReceiver). Permissions include INTERNET, location (fine/coarse/background), foreground service, boot, SMS send/receive/read, camera, phone state, notifications. `usesCleartextTraffic=true`. Consistent.

---

## 4. PowerShell directory mess — none found at the root

| Path | Status |
|------|--------|
| `C:\Users\user\build` | clean (none) |
| `c:\xampp\htdocs\TRACEIT\.dart_tool` | clean (none) |
| `c:\xampp\htdocs\TRACEIT\pubspec.lock` | clean (none) |
| `c:\xampp\htdocs\TRACEIT\build` | clean (none) |
| `c:\xampp\htdocs\TRACEIT\pubspec.yaml` | clean (none — only `flutter_app\pubspec.yaml` exists) |

The concern that "different PowerShell windows / different directories created stray build artifacts" did **not** materialize at the TRACEIT root or in the user home. All build output is correctly contained inside `flutter_app\build\`. The only non-app sibling folder is `flutter_snippets\` (see §6).

> Note: the terminal session degraded partway through this investigation, so `C:\Users\user\Downloads\build`, `C:\Users\user\Downloads\trace_it\build`, and `C:\Users\user\.dart_tool` could not be re-verified at the end. These are normal artifacts of any Flutter project that ran `pub get`/`flutter build` and are not relevant to the active workspace's harmony; their presence would not constitute a "mess."

---

## 5. Server-side harmony (`c:\xampp\htdocs\TRACEIT\`)

**`api/` contents:** `ack.php`, `command.php`, `ping.php`, `register.php`, `send_command.php`.

| Check | Status |
|-------|--------|
| `api/photo_result.php` | **MISSING — create it** |
| `uploads/` directory | missing now, but `ack.php` auto-creates it (`mkdir …, true`) on first PHOTO — not a hard blocker |
| `install.php` | gone ✓ |
| `command.php` expired-lease fix | ✓ present |

**`command.php` lease fix confirmed** (`api/command.php`):
```php
SELECT id, command, payload FROM commands
 WHERE device_id=$did AND (status='pending' OR (status='sent' AND updated_at < NOW() - INTERVAL 90 SECOND))
 ORDER BY id ASC LIMIT 1
```
The `status='sent' AND updated_at < NOW() - INTERVAL 90 SECOND` clause re-queues a command whose ack is older than 90 seconds — the fix is in place.

**The photo_result.php gap (confirmed by code):** `assets/app.js` (line ~114) polls:
```js
const res = await fetch(`api/photo_result.php?command_id=${commandId}`);
const data = await res.json();
if (data.ok && data.photo_url) { ... img.src = data.photo_url + '?t=' + Date.now(); }
```
It expects `{ ok: true, photo_url: "..." }`. The endpoint does not exist, so the dashboard's PHOTO result panel will 404 (silently caught) forever.

**PHOTO is half-built across the whole stack:**
- **Client capture — `command_handler.dart` `_photo()`:** STUB. It acks `ok: false, result: 'photo not yet implemented'`. The app never opens the camera and never uploads an image.
- **`api.dart` `ack(imageBase64:)`:** wired ✓ (sends base64 in the ack JSON body).
- **`ack.php`:** handles it ✓ — marks command done, and if `$in['image']` present, strips the data-URI prefix, decodes base64, writes `uploads/photo_$cid.jpg` (creates `uploads/` if missing).
- **`photo_result.php`:** missing ✗.
- **Dashboard poll (`app.js`):** present ✓ but cannot succeed until `photo_result.php` exists **and** the client actually captures.

So even after creating `photo_result.php`, no photo will appear until `_photo()` is implemented client-side. The `camera` package is already in the workspace pubspec, so the dependency is ready.

---

## 6. `flutter_snippets\` folder

Contents: `ping.dart`, `register.dart`.

Both are **standalone reference/example snippets**, not app code:
- `register.dart`: a `registerDevice({...})` function that takes `serverUrl` as a parameter and posts to `$serverUrl/api/register.php`.
- `ping.dart`: a `sendPing({...})` function that takes `serverUrl` and posts to `$serverUrl/api/ping.php`.

They live at `c:\xampp\htdocs\TRACEIT\flutter_snippets\` — **outside** the `flutter_app` project — so they cannot be imported by the app (the app uses `lib/services/api.dart` with the hardcoded `AppConfig`). They are leftover design-time reference snippets, used nowhere. Safe to keep as documentation or delete.

---

## 7. Build warning worth flagging (from user message #8)

The `flutter run` log warned that `battery_plus` and `device_info_plus` apply the Kotlin Gradle Plugin (KGP) and will fail to build in future Flutter versions. This traces directly to the **workspace** pubspec's older pins: `device_info_plus ^10.1.0` and `battery_plus ^6.0.1`. The download's newer pins (`device_info_plus ^13.2.0`, `battery_plus ^7.1.1`) support Built-in Kotlin and would resolve it.

---

## Conclusions & recommendations (implement nothing — recommendations only)

1. **APK size:** no problem. 107,270,067 bytes = 102.3 MiB; the phone is correct. Optionally shrink with a release/split-ABI build (also helps the vivo install).
2. **Project sync:** the two projects are divergent. **The workspace (`flutter_app`) is the source of truth** and is more functional. Do not adopt the download wholesale (its `api.dart` lacks the ngrok header and photo support and would break). If the download's newer deps are wanted, **port only the dependency version bumps** (`device_info_plus ^13.2.0`, `battery_plus ^7.1.1`, optionally `geolocator ^14`, `camera ^0.12`, `permission_handler`) into the workspace pubspec after confirming API compatibility — do not port the download's source files.
3. **Orphan cleanup (workspace):** delete `lib/services/api_service.dart` (unreferenced) and the stray `app/src/main/java/` tree (v1-embedding leftover). Optionally delete `flutter_snippets/` or leave it as reference. (The stray `lib/check.php` is in the *download*, not the workspace, so it does not affect the active build.)
4. **Server fix:** create `api/photo_result.php` to serve `{ ok: true, photo_url: 'uploads/photo_<id>.jpg' }` for a done PHOTO command (the dashboard already polls it). `uploads/` will be auto-created by `ack.php`.
5. **Feature completion:** implement `CommandHandler._photo()` (camera capture → base64 → `Api.ack(..., imageBase64:)`) so the PHOTO pipeline actually produces a file; until then the dashboard panel and `photo_result.php` have nothing to show.
6. **No PowerShell mess to clean up:** root and user home are clean; build output is correctly contained in `flutter_app\build\`.

### Verified vs. not verified
- **Verified by reading code:** APK size; all file diffs; api.dart/ngrok-header/photo differences; setup_screen contents (no Server URL field); config.dart equality; Android folder structure + manifest v2 + receivers; `command.php` lease fix; `ack.php` photo save + auto-mkdir; `app.js` photo_result polling; orphan `api_service.dart` (zero references); root-level cleanliness.
- **Not verified (terminal degraded mid-investigation):** presence of `C:\Users\user\Downloads\build`, `C:\Users\user\Downloads\trace_it\build`, `C:\Users\user\.dart_tool`. These are expected Flutter artifacts and immaterial to the active workspace; flagged for transparency.
