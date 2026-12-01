# TRACEIT Flutter App — Audit Review

**Reviewer:** Kiro (automated code review step)  
**Commit reviewed:** `72ef082` — *fix: code quality audit — 12 bugs fixed, release AAB built*  
**Date:** 2025-07-15

---

## (a) Issues Found During Audit and Fix Status

| # | Issue | Fixed? |
|---|-------|--------|
| 1 | `config.dart` hardcoded static URL — all endpoints resolved at compile time, server URL could not be changed without rebuild | ✅ Fixed |
| 2 | `api.dart` all five endpoints used the old `AppConfig.baseUrl` static constant instead of the new async getter | ✅ Fixed |
| 3 | `home_screen.dart` `_toggleService()` invoked `'stop'` instead of `'stopService'` — stop button did nothing | ✅ Fixed |
| 4 | `home_screen.dart` `_resetDevice()` same wrong event name `'stop'` | ✅ Fixed |
| 5 | `home_screen.dart` `_load()` read `AppConfig.baseUrl` (the static constant) instead of the async getter, so displayed URL never updated | ✅ Fixed |
| 6 | `background_service.dart` missing `'ping_now'` listener — the HomeScreen "SEND PING NOW" button invoked an event that nothing handled | ✅ Fixed |
| 7 | `command_handler.dart` liveness probe used `'getAdminStatus'`/`'adminStatusResult'` events, colliding with the concurrent admin-status request in `_sendLocation` | ✅ Fixed — renamed to `'probeLiveness'`/`'probeLivenessResult'` |
| 8 | `command_handler.dart` camera permission used `Permission.camera.request()` from the background isolate — Android blocks permission dialogs from background services | ✅ Fixed — changed to `Permission.camera.status` (read-only) |
| 9 | `main.dart` missing `'probeLiveness'` handler — the probe would always time out, breaking PHOTO for the renamed event pair | ✅ Fixed — `_registerMainIsolateHandlers()` now handles `'probeLiveness'` |
| 10 | `MainActivity.kt` `ring` method used deprecated `setAudioStreamType(STREAM_ALARM)` (removed in API 34) | ✅ Fixed — replaced with `setAudioAttributes(USAGE_ALARM)` |
| 11 | `network_security_config.xml` missing `ngrok-free.dev` domain — the active server URL's TLD was not whitelisted, causing HTTPS failures | ✅ Fixed — domain added |
| 12 | `pubspec.yaml` contained unused `camera` and `flutter_local_notifications` packages, adding dead dependencies | ✅ Fixed — both removed |

---

## (b) Fixes Applied

1. **`config.dart`** — Added `getBaseUrl()` async method reading `'base_url'` from `SharedPreferences`, falling back to the ngrok URL. Added five async getters (`apiRegister`, `apiPing`, `apiCommand`, `apiAck`, `apiSimAlert`) that compose the base URL at call time.

2. **`api.dart`** — All five `http` calls updated to `await AppConfig.apiXxx` so they pick up runtime URL changes.

3. **`home_screen.dart`** — `_toggleService()` and `_resetDevice()` changed from `invoke('stop')` to `invoke('stopService')`. `_load()` now calls `await AppConfig.getBaseUrl()` for display.

4. **`background_service.dart`** — Added `service.on('ping_now').listen(...)` that immediately calls `_sendLocation` and `_pollCommands`, wiring up the manual ping button.

5. **`command_handler.dart`** — Liveness probe renamed to dedicated `'probeLiveness'`/`'probeLivenessResult'` event pair. Camera permission changed from `request()` to `status` (read-only check).

6. **`main.dart`** — Added `service.on('probeLiveness').listen(...)` handler that replies with `'probeLivenessResult'`.

7. **`MainActivity.kt`** — `ring` method now uses `AudioAttributes.Builder().setUsage(USAGE_ALARM).setContentType(CONTENT_TYPE_SONIFICATION)` instead of the removed `setAudioStreamType`.

8. **`network_security_config.xml`** — Added `<domain includeSubdomains="true">ngrok-free.dev</domain>`.

9. **`pubspec.yaml`** — Removed unused `camera: ^0.x` and `flutter_local_notifications` dependencies.

---

## (c) Acceptable / By-Design Items

- **`wipeData` LOLLIPOP_MR1 guard** (`Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP`) in `MainActivity.kt` is dead code because `minSdk` is already 21. Harmless; left in place.
- **Camera permission must be granted during setup (foreground)** — the background service cannot show a permission dialog. This is an Android platform constraint, not a bug.
- **`ngrok-skip-browser-warning` header on all requests** — intentional for the development/demo ngrok tunnel. No production impact once the server URL is updated via `SharedPreferences`.
- **`AppConfig.baseUrl` static constant kept** — still used by `HomeScreen` as a display-only fallback label before async load completes. Not a URL resolution path.
- **APK size reduction (192 MB → 55 MB → AAB 51 MB)** — expected; removing unused packages and switching to AAB format (which strips unused ABI slices at install time) explains the reduction.

---

## (d) AAB File Path and Size

| Field | Value |
|-------|-------|
| Path | `build/app/outputs/bundle/release/app-release.aab` |
| Full path | `C:\xampp\htdocs\TRACEIT\flutter_app\build\app\outputs\bundle\release\app-release.aab` |
| Size (commit message) | **51.0 MB** |
| Size (verified on disk) | **50.97 MB** |
| Build time (Gradle) | 153.6 s |

The file is present on disk at the reported path and matches the commit-reported size. `flutter build appbundle --release` succeeded.

---

## (e) Overall Verdict

**CLEAN**

All 12 audit bugs were fixed. The stop-service event name mismatch (`'stop'` → `'stopService'`), the `ping_now` handler, the deprecated `setAudioStreamType` API, the URL dynamic-read pattern, and the PHOTO command's liveness-probe race condition are all correctly implemented. The AAB built successfully at 51 MB and is present on disk. No remaining null-safety issues, hardcoded URL resolution paths, or crash risks were found in the reviewed files.
