# SIM Change Detection — Code Review

## Scope
Review of the SIM card change detection implementation against the eight numbered task requirements.

---

## Requirement-by-requirement findings

### Req 1 — Kotlin `getSimInfo` (MainActivity.kt)
Present on the existing `traceit/admin` MethodChannel. Returns a 4-key map: `iccid`, `phoneNumber`, `iccid2`, `phoneNumber2`. Handles missing `READ_PHONE_STATE` permission (returns `{iccid: null, phoneNumber: null}`), handles `SecurityException` on individual reads with `catch (_: SecurityException)`, and wraps the entire block in a top-level `try/catch` that returns nulls on any unexpected exception. Dual-SIM reads slot 1 via `SubscriptionManager.activeSubscriptionInfoList` guarded behind `Build.VERSION.SDK_INT >= LOLLIPOP_MR1`. **PASS**

### Req 2 — `register.php` `sim_iccid`
`$sim_iccid` is read from the POST body via `clean()`. Bound as the 5th positional parameter (`'issss'`) in a prepared statement covering both the INSERT column list and the `ON DUPLICATE KEY UPDATE` clause. A migration file `db_migrations/add_sim_iccid.sql` adds the column (`VARCHAR(22) NULL`) to the live schema. **PASS**

### Req 3 — Flutter storage (`storage.dart`)
`saveRegisteredIccid(String iccid)` and `getRegisteredIccid()` both present, using the key `'registered_iccid'` in SharedPreferences. **PASS**

### Req 4 — Setup screen (`setup_screen.dart`)
Invokes `getSimInfo` via MethodChannel before calling `Api.register`, saves the ICCID with `Storage.saveRegisteredIccid` when non-empty, and passes `simIccid` as a named argument to `Api.register`. **PASS**

### Req 5 — Background service (`background_service.dart`)
`_checkSimChange()` is called at service start and inside every `Timer.periodic(60s)` tick. It reads the current ICCID from the MethodChannel, returns immediately if null/empty, compares to the stored baseline, calls `Api.reportSimChange` on mismatch, then updates the stored ICCID. Dual-SIM slot 1 is handled with a parallel `registered_iccid2` SharedPreferences key. The initial-baseline case (no stored ICCID) is handled without sending a false alert. **PASS**

### Req 6 — `Api.reportSimChange` and `AppConfig.apiSimAlert`
`reportSimChange` POSTs `{device_uid, new_number, iccid}` as JSON to `AppConfig.apiSimAlert`. `AppConfig.apiSimAlert` is defined in `config.dart` as `'$baseUrl/api/sim_alert.php'`. **PASS**

### Req 7 — `sim_alert.php`
Accepts POST `{device_uid, new_number, iccid}`. Looks up device + owner phone via JOIN. Fetches trusted numbers; falls back to owner phone if the list is empty. Builds an SMS message including the new number and a Google Maps URL using the last known coordinates. Sends via `send_sms()` to each recipient. Updates `devices.sim_iccid` with the new ICCID. Returns `{ok: true}`. **PASS**

### Req 8 — `config.php` SMS comment block
A multi-line explanatory comment block appears above the SMS constants describing how to enable live SMS (sign up at Africa's Talking, copy API key, set `SMS_ENABLED = true`). `SMS_ENABLED` remains `false` and `AT_API_KEY` remains `'YOUR_KEY'`. **PASS**

### Req 9 — No regressions
`ping.php`, `command.php`, and `ack.php` are unmodified. `register.php` only adds an optional `sim_iccid` field; the existing required fields and logic are intact. The `Api` class retains all existing methods (`register`, `ping`, `poll`, `ack`) unchanged. The background service retains `_sendLocation` and `_pollCommands` unchanged. **PASS**

---

## Notes (non-blocking)

- `clean()` runs `htmlspecialchars()` on the ICCID in `sim_alert.php`. ICCIDs are purely numeric, so no HTML entities can appear; this is harmless.
- `MethodChannel` use inside the background isolate is safe because `flutter_background_service_android` creates its own `FlutterEngine`, registering native plugins automatically. This is consistent with how existing commands already use MethodChannels from the same isolate.

---

## Verdict

**APPROVED** — all eight requirements are met, no regressions are introduced, and no correctness, security, or data failures were found.
