# TRACE PIN Investigation Report

## Summary Answer

**A TRACE PIN is a numeric password you choose yourself when you first set up the TRACE IT mobile app.** You are never assigned one by the system — you create it. It is entered during the one-time device registration flow in the Flutter app (the "Setup this device for tracking" screen), stored as a bcrypt hash in the server database, and never displayed again after setup. There is no profile page, no PIN retrieval page, and no "forgot PIN" flow anywhere in the application. If you forget your TRACE PIN, the only recovery path is to reset the app and re-register with a new PIN.

---

## Evidence

### 1. What is the TRACE PIN?

The TRACE PIN is a user-chosen numeric code (minimum 4 digits) that authorises remote commands from the web dashboard. It is stored in the `devices.trace_pin` column as a bcrypt hash. It is **not** a login credential — the web dashboard uses a phone-number + OTP flow for authentication. The PIN is a separate second factor specifically for sending LOCK, RING, PHOTO, and WIPE commands to a device.

**Source — `flutter_app/lib/screens/home_screen.dart`, line 277:**
```dart
_InfoItem(icon: Icons.security,
    text: 'Your TRACE PIN is required to send any command from the dashboard.'),
```

**Source — `assets/app.js` (dashboard command handler):**
```js
const pin = prompt(`Enter TRACE PIN to send ${cmd}:`);
```
Every time a dashboard user clicks a command button, the browser prompts for the PIN. It is then sent to `api/send_command.php` and verified with `password_verify()`.

---

### 2. How is it generated or assigned?

The PIN is **entirely user-chosen, not generated**. The user types it into the app setup form. The server never creates or suggests a PIN.

**Registration flow:**

1. On first launch the app routes to `SetupScreen` (`flutter_app/lib/screens/splash_screen.dart`).
2. The setup form (`flutter_app/lib/screens/setup_screen.dart`) shows two fields: **TRACE PIN** and **Confirm TRACE PIN**. Validation requires at least 4 digits and both fields to match.
3. On submit, `Api.register()` POSTs the plain-text PIN to `api/register.php` along with the phone number, device UID, device name, and trusted numbers.
4. `api/register.php` immediately hashes the PIN with `password_hash($pin, PASSWORD_DEFAULT)` (bcrypt) and stores it in `devices.trace_pin`. The plain-text PIN is never persisted anywhere.

**Relevant code — `api/register.php`, lines 25–33:**
```php
$hash = password_hash($pin, PASSWORD_DEFAULT);

$stmt = $conn->prepare(
    "INSERT INTO devices (user_id, device_uid, device_name, trace_pin, online, last_seen)
     VALUES (?,?,?,?,1,NOW())
     ON DUPLICATE KEY UPDATE device_name=VALUES(device_name), trace_pin=VALUES(trace_pin), ..."
);
$stmt->bind_param('isss', $uid, $device_uid, $device_name, $hash);
```

**Relevant code — `flutter_app/lib/screens/setup_screen.dart`, lines 31–33:**
```dart
if (pin.length < 4) { _err('PIN must be at least 4 digits'); return; }
if (pin != _pin2.text.trim()) { _err('PINs do not match'); return; }
```

---

### 3. Where in the UI can a user find or retrieve it?

Nowhere. The PIN is entry-only. After setup completes:

- The app navigates to `HomeScreen`, which shows phone number, device name, device UID, server URL, last ping time, and admin status — **not the PIN** (`home_screen.dart`).
- The web dashboard (`dashboard.php`) displays device cards with battery, accuracy, last-seen time, and a map — **not the PIN**.
- There is no profile page, settings page, account page, or any other screen in either the Flutter app or the PHP web app.

A search across all PHP and Dart files for `profile`, `change.*pin`, `reset.*pin`, and `forgot.*pin` returned **no matches**.

---

### 4. Is there a registration, profile, or account page that shows it?

No. The only pages in the web application are:

| File | Purpose |
|---|---|
| `index.php` | Phone-number + OTP login |
| `dashboard.php` | Device tracking dashboard |
| `logout.php` | Session termination |
| `api/register.php` | Device registration endpoint |
| `api/send_command.php` | Command dispatch endpoint |
| `api/ping.php` | Location ping endpoint |
| `api/ack.php` | Command acknowledgement endpoint |
| `api/command.php` | Command polling endpoint |
| `api/photo_result.php` | Photo result endpoint |

There is no profile, settings, account, or PIN-management page.

---

## Conclusions

The TRACE PIN design has two significant gaps:

### Gap 1 — No "forgot PIN" or PIN reset flow (high impact)

If a user forgets their TRACE PIN, they have no recovery path short of resetting the app (which wipes all saved settings and forces full re-registration). The app's own dashboard button hint says the PIN is required for every command, so forgetting it makes the LOCK, RING, PHOTO, and WIPE commands completely inaccessible.

**Recommendation:** Add a PIN change/reset flow. The simplest approach that matches the existing OTP infrastructure:
- In the web dashboard, add a "Change PIN" button that sends an OTP to the registered phone number via the existing `send_sms()` / OTP table mechanism.
- After OTP verification, let the user set a new PIN, which calls a new `api/update_pin.php` endpoint that re-hashes and saves it.

### Gap 2 — PIN is never confirmed back to the user after setup (medium impact)

After registration succeeds, the app navigates away and there is no confirmation screen summarising what PIN was set. If the user mistyped the PIN (and also mistyped the confirmation the same way), they will not notice until they try to issue a command.

**Recommendation:** Add a brief post-registration confirmation screen or snackbar that reminds the user of the PIN length they entered (not the value) and advises them to note it down.

### Gap 3 — Plain-text PIN travels over HTTP in development (low impact, production risk)

The registration POST sends the PIN in plain text in the JSON body. In production over HTTPS this is acceptable, but `config.php` defaults to HTTP and `AppConfig.baseUrl` in the Flutter app is set to an ngrok URL. If that URL is plain HTTP, the PIN is exposed in transit.

**Recommendation:** Enforce HTTPS in the `AppConfig.baseUrl` configuration before production deployment, and add a server-side check that rejects registrations over non-HTTPS connections.

---

## For the user asking "How do I get my TRACE PIN?"

Your TRACE PIN is the numeric code you typed into the **TRACE IT** app when you first set it up on your phone. It was entered in the "TRACE PIN" and "Confirm TRACE PIN" fields on the setup screen. No PIN is generated or emailed to you — you chose it yourself.

If you remember it, use it in the dashboard command prompt when you click LOCK, RING, PHOTO, or WIPE.

If you have forgotten it, there is currently no reset option in the application. The only workaround is to open the app, tap the **Reset Device** button (trash icon in the top-right of the home screen), and go through the setup flow again, choosing a new PIN. This will re-register your device with the new PIN.
