# TRACEIT — SIM Card Notification Investigation Report

**Date:** Investigation of workspace at `c:\xampp\htdocs\TRACEIT`  
**Purpose:** Understand current architecture before implementing SIM card change notifications.

---

## Summary Answers

| Question | Answer |
|---|---|
| App architecture | Dual: a **PWA** (PHP/MySQL dashboard) + a **Flutter/Android** companion app. Both are present and active. |
| Trusted number storage | `trusted_numbers` table, `phone` column (VARCHAR 20), linked to a device by `device_id`. |
| SIM card change detection | **Not implemented anywhere.** No code detects SIM swaps. |
| Notification mechanism | SMS via Africa's Talking API (`send_sms()` in `includes/functions.php`). Currently disabled (`SMS_ENABLED = false`), logs to `sms.log` in dev mode. |
| Location storage | `devices` table (`lat`, `lng`, `accuracy` columns) for the live/current position, plus `locations` table for historical pings. GPS is from the Flutter app via the `geolocator` package, pushed to `api/ping.php` every 60 seconds. |
| Database schema | Six tables: `users`, `devices`, `trusted_numbers`, `locations`, `commands`, `otps`. Full schema below. |
| PHP API endpoints | Six endpoints under `api/`. Detailed below. |

---

## 1. Architecture

### 1.1 Web PWA (browser dashboard)

- **Entry points:** `index.php` (OTP login), `dashboard.php` (device map/commands), `logout.php`
- **Stack:** PHP 8.x + MySQL (XAMPP), vanilla JS, Leaflet.js for maps
- **PWA manifest:** `manifest.json` with `display: standalone`, icons at 192×512px
- **Service worker:** `sw.js` — caches the app shell (`index.php`, `dashboard.php`, `style.css`, `app.js`, `manifest.json`) and uses network-first with cache fallback for all same-origin GET requests. API calls under `/TRACEIT/api/` are excluded from the SW and always go to the network.
- **Install metadata:** `<meta name="mobile-web-app-capable">`, `<meta name="apple-mobile-web-app-capable">`, Apple touch icon — the web app can be added to the home screen on Android Chrome and Safari iOS.

### 1.2 Flutter/Android companion app

Located at `flutter_app/`. This is a **full Android native app** (not Capacitor/Cordova), built with Flutter.

Key Dart files:
- `lib/main.dart` — initialises background service, registers MethodChannel handlers for camera/lock/wipe
- `lib/config.dart` — hardcodes the server `baseUrl` (currently `https://cozily-wired-isolated.ngrok-free.app/TRACEIT`)
- `lib/screens/setup_screen.dart` — first-launch registration form (phone, PIN, trusted numbers)
- `lib/screens/home_screen.dart` — status screen showing ping timestamps and device admin status
- `lib/screens/splash_screen.dart` — routes to `HomeScreen` or `SetupScreen` based on registration state
- `lib/services/background_service.dart` — foreground service; pings location + polls commands every 60 s
- `lib/services/api.dart` — HTTP client for all server calls (register, ping, poll, ack)
- `lib/services/storage.dart` — SharedPreferences wrapper for `device_uid`, `phone`, `trusted` list, `registered` flag
- `lib/services/command_handler.dart` — executes LOCK/RING/PHOTO/WIPE commands from the server

Native Kotlin files (`android/app/src/main/kotlin/com/traceit/app/`):
- `MainActivity.kt` — exposes `traceit/admin` MethodChannel: `requestAdmin`, `isAdmin`, `lockNow`, `wipeData`, `ring`, `capturePhoto`
- `TraceAdminReceiver.kt` — Device Policy Manager receiver (enables lock/wipe)
- `SmsReceiver.kt` — receives SMS broadcasts; **currently only logs** (`Log.d`), does nothing actionable
- `BootReceiver.kt` — restarts `MainActivity` on `BOOT_COMPLETED`

**Android permissions declared** (`AndroidManifest.xml`):
`INTERNET`, `ACCESS_FINE/COARSE/BACKGROUND_LOCATION`, `FOREGROUND_SERVICE`, `RECEIVE_BOOT_COMPLETED`, `WAKE_LOCK`, `SEND_SMS`, `RECEIVE_SMS`, `READ_SMS`, `CAMERA`, `READ_PHONE_STATE`, `READ_PHONE_NUMBERS`, `POST_NOTIFICATIONS`, `VIBRATE`

> Note: `READ_PHONE_STATE` and `READ_PHONE_NUMBERS` are already declared — these are needed to read the SIM serial (ICCID) and phone number, which is good news for the upcoming feature.

---

## 2. Trusted Number Storage

**Table:** `trusted_numbers`  
**Relevant columns:**

| Column | Type | Notes |
|---|---|---|
| `id` | INT PK | auto-increment |
| `device_id` | INT FK → `devices.id` | which device this number belongs to |
| `phone` | VARCHAR(20) | E.164-normalised phone number |

**Registration flow:**
1. Flutter `SetupScreen` collects the user's phone, a PIN, device name, and an optional list of trusted numbers (comma- or newline-separated).
2. It calls `Api.register()` → `POST api/register.php`.
3. `api/register.php` upserts a row in `users` (by phone), upserts a row in `devices`, then **deletes all existing `trusted_numbers` for that device** and inserts the new list fresh.
4. Phone numbers are normalised to Zambian E.164 format (`260XXXXXXXXX`) by `normalize_phone()` in `includes/functions.php`.

**Local storage (Flutter):** The trusted list is also saved to `SharedPreferences` under key `trusted` via `Storage.saveTrusted()`, but this local copy is only used to pre-populate the setup form on re-registration — the server `trusted_numbers` table is the authoritative source.

---

## 3. SIM Card Change Detection

**Current state: nothing exists.**

A search across all `.kt`, `.dart`, and `.php` files found zero references to:
- `iccid`, `ICCID`, `getSimSerialNumber`, `getSubscriberId`
- `SIM_CHANGED`, `simChange`, `sim_change`
- `PhoneStateListener`, `TelephonyManager.getSimState()`

`SmsReceiver.kt` is registered and receives `SMS_RECEIVED` broadcasts, but it only logs the sender and body with `Log.d` — it does not parse any commands, does not check for SIM changes, and does not call back to the server.

The permissions `READ_PHONE_STATE` and `READ_PHONE_NUMBERS` are declared in the manifest but unused in Dart or Kotlin code.

**What needs to be built from scratch:**
- A mechanism in the Flutter/Kotlin layer to detect that the SIM has changed (read the ICCID or phone number at registration, store it, compare it in the background service or on each boot)
- A new PHP endpoint to receive the SIM-change alert
- Server-side logic to send SMS notifications to all `trusted_numbers` with the new SIM number and the last known location

---

## 4. Notification Mechanism

The app has **one notification channel: SMS via Africa's Talking.**

### 4.1 `send_sms($to, $msg)` — `includes/functions.php` lines 50–65

```
POST https://api.africastalking.com/version1/messaging
Headers: apiKey: AT_API_KEY
Body: username, to, message
```

**Configuration** (`config.php`):
- `SMS_ENABLED = false` — the function is currently **disabled in all environments**
- `AT_USERNAME = 'sandbox'` — Africa's Talking sandbox account
- `AT_API_KEY = 'YOUR_KEY'` — placeholder, not a real key

When `SMS_ENABLED` is `false`, `send_sms()` appends to `sms.log` instead of making the HTTP call. The log confirms OTP delivery has been tested extensively (140+ entries spanning Sep–Nov 2026).

**Current uses of `send_sms()`:** Only called in `index.php` to deliver OTP codes during login. It is **not called anywhere else** — no alert is sent on SIM change, command execution, or any other event.

### 4.2 No push notifications

`pubspec.yaml` includes `flutter_local_notifications: ^17.2.2`, but this is for local (on-device) notifications (e.g., the foreground service notification "System Service — Running in background"). There is no Firebase Cloud Messaging (FCM), no web push, and no email integration anywhere in the codebase.

---

## 5. Location Data

### 5.1 Current (live) location — `devices` table

| Column | Type | Notes |
|---|---|---|
| `lat` | DECIMAL(10,7) | Last known latitude |
| `lng` | DECIMAL(10,7) | Last known longitude |
| `accuracy` | FLOAT | GPS accuracy in metres |
| `battery` | INT | Battery % at last ping |
| `online` | TINYINT | 1 if `last_seen` < 3 min ago |
| `last_seen` | DATETIME | Timestamp of last ping |

### 5.2 Location history — `locations` table

| Column | Type |
|---|---|
| `id` | INT PK |
| `device_id` | INT FK → `devices.id` |
| `lat` | DECIMAL(10,7) |
| `lng` | DECIMAL(10,7) |
| `accuracy` | FLOAT |
| `battery` | INT |
| `created_at` | DATETIME |

Every ping from the Flutter app inserts a row here (`api/ping.php` line ~50), giving a full location history.

### 5.3 Tracking mechanism

- Flutter `background_service.dart`: calls `Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.high, timeLimit: 20s)` every 60 seconds in a foreground Android service
- Result is POSTed as JSON to `api/ping.php` with `{device_uid, lat, lng, accuracy, battery}`
- The server updates `devices` and inserts into `locations`
- Dashboard (`app.js`) polls `api/ping.php?status=1&device_id=N` every 15 s and updates the Leaflet marker

---

## 6. Full Database Schema

Database name: `traceit`

### `users`
| Column | Type | Notes |
|---|---|---|
| `id` | INT PK AI | |
| `phone` | VARCHAR(20) UNIQUE | E.164 normalised |
| `name` | VARCHAR(100) NULL | Unused — no UI to set it |
| `created_at` | DATETIME | DEFAULT current_timestamp() |

### `devices`
| Column | Type | Notes |
|---|---|---|
| `id` | INT PK AI | |
| `user_id` | INT FK → users.id | |
| `device_uid` | VARCHAR(64) UNIQUE | UUID generated by Flutter on first install |
| `device_name` | VARCHAR(100) NULL | e.g. "Samsung A12" |
| `trace_pin` | VARCHAR(255) | bcrypt hash of the PIN |
| `battery` | INT DEFAULT 0 | |
| `lat` | DECIMAL(10,7) DEFAULT 0 | Current latitude |
| `lng` | DECIMAL(10,7) DEFAULT 0 | Current longitude |
| `accuracy` | FLOAT DEFAULT 0 | GPS accuracy metres |
| `online` | TINYINT DEFAULT 0 | Computed by PHP on read |
| `last_seen` | DATETIME NULL | |
| `created_at` | DATETIME | DEFAULT current_timestamp() |

### `trusted_numbers`
| Column | Type | Notes |
|---|---|---|
| `id` | INT PK AI | |
| `device_id` | INT FK → devices.id | |
| `phone` | VARCHAR(20) | E.164 normalised |

### `locations`
| Column | Type | Notes |
|---|---|---|
| `id` | INT PK AI | |
| `device_id` | INT FK → devices.id | |
| `lat` | DECIMAL(10,7) NULL | |
| `lng` | DECIMAL(10,7) NULL | |
| `accuracy` | FLOAT NULL | |
| `battery` | INT NULL | |
| `created_at` | DATETIME | DEFAULT current_timestamp() |

### `commands`
| Column | Type | Notes |
|---|---|---|
| `id` | INT PK AI | |
| `device_id` | INT FK → devices.id | |
| `command` | VARCHAR(20) | LOCK / RING / PHOTO / WIPE |
| `payload` | TEXT NULL | Optional extra data |
| `status` | ENUM(pending, sent, done, failed) DEFAULT pending | |
| `result` | TEXT NULL | ACK message from device |
| `created_at` | DATETIME | DEFAULT current_timestamp() |
| `updated_at` | DATETIME | ON UPDATE current_timestamp() |

### `otps`
| Column | Type | Notes |
|---|---|---|
| `id` | INT PK AI | |
| `phone` | VARCHAR(20) | |
| `code` | VARCHAR(6) | 6-digit OTP |
| `expires_at` | DATETIME | NOW() + OTP_TTL (300 s) |
| `used` | TINYINT DEFAULT 0 | |
| `created_at` | DATETIME | DEFAULT current_timestamp() |

---

## 7. PHP API Endpoints

All endpoints live under `api/`. All call `cors_headers()` first (returns `Access-Control-Allow-Origin: *`).

### `GET/POST api/ping.php`

**Two modes:**

| Mode | Trigger | What it does |
|---|---|---|
| Dashboard poll | `GET ?status=1&device_id=N` | Returns `{ok, lat, lng, battery, accuracy, online, last_seen}` for one device. `online` is computed: true if `last_seen` < 180 s ago. |
| Device push | `POST {device_uid, lat, lng, accuracy, battery}` | Updates `devices.lat/lng/accuracy/battery/online/last_seen`; inserts a row in `locations`. |

### `GET api/command.php`

**Trigger:** `GET ?device_uid=<uid>` (called by the Flutter app every 60 s)  
**What it does:** Finds the device by UID, returns the oldest `pending` or `sent`-but-stale (>90 s) command. Marks it `sent`. Returns `{ok, command, command_id, payload}` or `{ok, command: null}` when idle.

### `POST api/ack.php`

**Trigger:** `POST {command_id, ok, result, [image]}` (called by Flutter after executing a command)  
**What it does:** Sets `commands.status` to `done` or `failed`. If `ok=true` and `image` is present (base64 JPEG from PHOTO), saves it as `uploads/photo_<command_id>.jpg`.

### `GET api/photo_result.php`

**Trigger:** `GET ?command_id=N` (dashboard polls after issuing a PHOTO command)  
**What it does:** Checks `commands.status == 'done'` for a PHOTO command. If the file exists, returns `{ok: true, photo_url: "https://…/uploads/photo_N.jpg"}`. Returns `{ok: false, pending: true}` while still waiting.

### `POST api/register.php`

**Trigger:** Flutter `SetupScreen` on first launch / re-register  
**What it does:** Upserts `users` and `devices`, replaces all `trusted_numbers` for the device. Returns `{ok: true, device_id: N}`.

### `POST api/send_command.php`

**Trigger:** Dashboard button click (authenticated via PHP session)  
**What it does:** Verifies the session user owns the device, verifies the TRACE PIN (bcrypt), inserts a row in `commands`. Returns `{ok: true, command_id: N}`. Allowed commands: LOCK, RING, PHOTO, WIPE.

---

## Conclusions and Recommendations

### What is completely missing for the SIM notification feature

1. **No SIM change detection.** The Android app does not read the SIM ICCID or subscriber number at registration, does not store it, and does not monitor for changes. `SmsReceiver.kt` exists but is a stub that only logs.

2. **No SIM notification endpoint.** There is no server-side route to receive a SIM-change alert from the app.

3. **SMS sending is disabled.** `config.php` has `SMS_ENABLED = false` and a placeholder API key. This must be enabled with a real Africa's Talking key before any alert can actually be delivered.

### Recommended implementation plan

#### Flutter/Android side

**A. Store the SIM ICCID/phone number at registration**  
In `setup_screen.dart`, after the user taps "REGISTER DEVICE", read the SIM serial or subscriber number using the `TelephonyManager` via a new MethodChannel method (e.g., `getSimInfo` returning `{iccid, phoneNumber}`). Store the ICCID in SharedPreferences under a key like `registered_iccid`.

**B. Detect SIM change in the background service**  
In `background_service.dart`, during each 60-second tick (or on `BOOT_COMPLETED` via `BootReceiver`), read the current ICCID via the same MethodChannel. Compare it to the stored value. If different, call a new `Api.reportSimChange()` method and update the stored ICCID.

**C. Extend `BootReceiver.kt` or use a dedicated receiver**  
The `BootReceiver` currently only restarts `MainActivity`. The SIM comparison logic is better placed in the background service (already running) rather than a boot check alone, since users may swap SIMs without rebooting.

#### Server side

**D. Add `api/sim_alert.php`**  
Accept `POST {device_uid, new_number, iccid}`. Look up the device and its `trusted_numbers`. For each trusted number, call `send_sms()` with a message like:

```
TRACE IT ALERT: SIM changed on [device_name].
New number: [new_number]
Last location: https://maps.google.com/?q=[lat],[lng]
```

Fetch `lat`/`lng` from `devices` for the last known location link.

**E. Enable SMS in production**  
Set `SMS_ENABLED = true` and replace `AT_API_KEY` with a real Africa's Talking API key in `config.php` (or better: via an environment variable so the key is not in source code).

#### Schema change (optional but recommended)

Add a `sim_iccid` column to `devices` to record the ICCID stored at registration time, so the server also knows when to expect a change alert:

```sql
ALTER TABLE devices ADD COLUMN sim_iccid VARCHAR(22) NULL AFTER device_name;
```

Pass the ICCID in the `api/register.php` payload and store it there.

### Edge cases to handle

- **Dual-SIM devices:** `TelephonyManager` supports multiple slots; read slot 0 (primary) and optionally slot 1; store both ICCIDs.
- **Phone with no SIM:** Return gracefully — no ICCID to store; skip comparison.
- **SIM swap while app is force-stopped:** The `BootReceiver` will restart the app on next boot; the first ping will then catch the change.
- **Trusted numbers list is empty:** Send the alert to `users.phone` (the device owner's number) as a fallback.
- **New SIM number unknown:** `READ_PHONE_NUMBERS` permission is already declared. On Android 10+, `getLine1Number()` requires `READ_PHONE_NUMBERS`; it may return an empty string on some carriers — include a note in the SMS that the number could not be determined if blank.
