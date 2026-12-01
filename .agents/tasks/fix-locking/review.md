# Locking reliability: TOCTOU transaction, duplicate guard, admin_active propagation, status polling

This change hardens command delivery and adds admin-right visibility across the TRACEIT stack. The device-poll endpoint (`api/command.php`) now wraps its fetch-and-mark step in a `mysqli` transaction with `SELECT … FOR UPDATE`, closing the TOCTOU window where two concurrent polls could each deliver the same pending command. A new duplicate guard in `api/send_command.php` refuses to create a command of a type that already has a `pending` or `sent` row for that device. A new `admin_active` column on `devices` is written on registration and on every ping, fed from the Flutter app via a main-isolate bridge that asks the native side for Device Admin status; the dashboard surfaces that flag as a warning before sending LOCK/WIPE and polls a new `api/command_status.php` endpoint for the LOCK/WIPE outcome.

**Watch for:** `command_status.php` is unauthenticated and keys off a sequential `command_id`, so any caller can enumerate command outcomes across all devices; the duplicate guard in `send_command.php` is a non-atomic check-then-insert and can be defeated by concurrent sends; and `admin_active` is referenced explicitly in the new PHP, so the migration must run before deploy or registration and ping fatal-error.

**Verdict**: APPROVED

## High-level view

`command.php` opens a transaction, runs `SELECT … FOR UPDATE` for the next due command (a `pending` row, or a `sent` row older than 90 seconds for retry), flips it to `sent`, and commits. Two concurrent polls serialize on the row lock, so only one delivers a given command; the retry clause re-delivers unacked commands after 90 seconds and pairs with the duplicate guard to prevent stacking.

The duplicate guard in `send_command.php` blocks any new command whose type already has a `pending` or `sent` row, covering LOCK, RING, PHOTO, and WIPE. It is correct for sequential sends but is a check-then-insert without a transaction or unique constraint, so two concurrent sends of the same type can both pass the check and create two pending rows. Practical impact is low (double-LOCK is a no-op, WIPE has a typed confirmation), but it's the same race class the command.php fix addressed.

`admin_active` flows end to end. `register.php` writes it on insert and on re-registration via `ON DUPLICATE KEY UPDATE`; `ping.php` updates it on every ping when the field is present. Flutter reads Device Admin status through a `getAdminStatus` / `adminStatusResult` event pair — registered in `main.dart`'s `_registerMainIsolateHandlers`, invoked from `background_service.dart` before each ping with a 3-second timeout — because the background isolate can't reach the MainActivity MethodChannel directly. The dashboard passes `admin_active` into the page JSON and as a `data-admin` attribute, and `app.js` warns before LOCK/WIPE when it's falsy, then polls `command_status.php` for the outcome.

`command_status.php` exposes a command's `status` and `result` by `command_id`. It includes no auth and the id is an auto-increment sequence, so it's an unauthenticated, enumerable lookup of every command outcome in the system. The task accepts the integer-id trade-off for this app's context, but the endpoint also lacks the session check that sibling write endpoints enforce, which is a broader exposure than the sequential-id point alone.

<details>
<summary>Issues (6)</summary>

1. **Unauthenticated command_status endpoint** — `command_status.php` loads only `db.php` and `functions.php` (no `auth.php`, no session), and keys off a sequential `command_id`, so any caller can enumerate every command's status and result across all devices. `send_command.php` is auth-gated, making this inconsistent. Add a session/ownership check (verify the command belongs to a device the caller owns), or consciously accept the exposure for this app's threat model.
2. **Duplicate guard is a racy check-then-insert** — `send_command.php` runs the dup `SELECT` then a separate `INSERT` with no transaction or unique index, so two concurrent sends of the same type can both pass and create two pending rows. Make the guard atomic: a unique index on `(device_id, command)` for active rows, or a transaction with `FOR UPDATE`, or `INSERT … ON DUPLICATE KEY`.
3. **Stuck `sent` command blocks re-issuing that type** — the dup guard treats any `pending`/`sent` row as blocking, and a command sent to a device that never acks stays `sent` (the 90s retry re-delivers but never expires it), so the user can't re-issue that command type. Add an expiry that flips long-unacked `sent` rows to `failed` (or excludes them from the dup check).
4. **admin_active must exist before deploy** — `register.php` inserts and `ping.php` updates `admin_active` explicitly, so if `add_admin_active.sql` hasn't been applied both endpoints fatal on "Unknown column." The migration is manual by design; ensure it runs before the new PHP is deployed.
5. **Retry window assumes updated_at auto-updates** — `command.php` re-delivers when `updated_at < NOW() - 90s`. If `commands.updated_at` lacks `ON UPDATE CURRENT_TIMESTAMP`, the window is measured from insert time, so a command that sat `pending` before first delivery can be re-delivered seconds after being marked `sent`. Confirm the column auto-updates on `UPDATE`.
6. **Dashboard poll window vs device retry timing** — `pollForLockStatus` gives up at ~120s, but `command.php` only re-delivers a missed command after 90s and the device polls every 60s, so a missed first delivery may only re-fire near the dashboard's timeout, producing a misleading "no confirmation" alert despite eventual success. Lengthen the dashboard window or shorten the retry threshold.

</details>

<details>
<summary>Details</summary>

### TOCTOU fix in command.php

`command.php` resolves the device id, opens a transaction, and runs `SELECT … FOR UPDATE` for the next due command; on a hit it flips the row to `sent` and returns it, on no hit it commits an empty result. `FOR UPDATE` sits after `ORDER BY … LIMIT`, where MySQL requires it, and `begin_transaction`/`commit`/`rollback` is the correct mysqli sequence. A second concurrent poll blocks on the row lock until the first commits, then re-evaluates the predicate — the just-sent row is no longer `pending`, so it isn't redelivered unless the 90s retry clause fires. [confirmed: the transaction + FOR UPDATE + UPDATE + commit sequence in `api/command.php`]

The retry clause re-delivers a `sent` command that the device never acked after 90 seconds, pairing with the duplicate guard to keep new same-type commands from stacking. It assumes `commands.updated_at` advances when the row is flipped to `sent`; see the timing concern below.

### Duplicate guard in send_command.php

The guard runs `SELECT id FROM commands WHERE device_id=? AND command=? AND status IN ('pending','sent') LIMIT 1` after auth and PIN verification and refuses with "A $cmd command is already pending" if a row exists. Because `$cmd` is the bound command value, the check covers all four types (LOCK, RING, PHOTO, WIPE). [confirmed]

The guard is a check-then-insert with no transaction and no unique constraint. Two requests that interleave their `SELECT` before either `INSERT` both observe no existing row and both insert, creating two pending commands of the same type; `command.php` then delivers one per poll cycle, and the dashboard only tracks the `command_id` from the first response, so the second row is delivered later, possibly after the dashboard stopped polling. Double-LOCK and double-RING are harmless; double-PHOTO captures two photos; double-WIPE is gated by the typed confirmation prompt so is unlikely in practice. [likely: the dup SELECT and INSERT are separate statements with no locking between them]

A stuck `sent` row also blocks re-issuing that command type until the device acks. A `failed` ack releases the slot, so a command that ran and failed can be retried; the problem is only the never-acked, truly-offline case, where the 90s retry keeps the row `sent` indefinitely. [likely: no expiry transitions `sent` to a terminal state]

### admin_active propagation

The migration adds `admin_active TINYINT(1) NOT NULL DEFAULT 0` to `devices`; `run_migration.php` is a manual runner. [confirmed]

`register.php` writes `admin_active` into the `INSERT … ON DUPLICATE KEY UPDATE`, so re-registration updates it via `admin_active=VALUES(admin_active)`. [confirmed: the column is written on insert and on duplicate-key update]

`ping.php` computes `$admin_active = isset($in['admin_active']) ? (int)(bool)$in['admin_active'] : null` and branches: when present it includes `admin_active=?` in the UPDATE; when absent it runs the legacy five-column update, so a ping that omits the field doesn't touch it. [confirmed: conditional UPDATE on each ping when the field is present]

Both endpoints reference the column in their SQL text (register always inserts it; ping includes it whenever the field is present, which is the normal Flutter path), so if the migration hasn't been applied, MySQL returns "Unknown column 'admin_active'" and the request fails. The migration is documented as manual, so this is a deploy-ordering requirement rather than a code defect, but there's no guard or fallback. [confirmed]

### Flutter main-isolate bridge

`main.dart`'s `_registerMainIsolateHandlers` (called from `main` after `initBackgroundService`) subscribes to `getAdminStatus`, invokes `MethodChannel('traceit/admin').invokeMethod<bool>('isAdmin')`, and fires back `adminStatusResult` with `{'ok': result == true}`, defaulting to `false` on exception. The indirection exists because the background isolate runs in its own FlutterEngine and cannot reach the MainActivity-registered MethodChannel directly, so it asks the main isolate to do it. [confirmed: the event is registered in `_registerMainIsolateHandlers` and replies on `adminStatusResult`]

`background_service.dart`'s `_getAdminStatus(service)` subscribes to `adminStatusResult`, invokes `getAdminStatus`, and returns the result with a 3-second timeout that cancels the subscription and resolves `false`. `_sendLocation` calls it before `Api.ping`. `setup_screen.dart` reads `isAdmin` directly via MethodChannel — it runs on the main isolate, so the bridge isn't needed there — and passes it to `Api.register`. [confirmed]

### Dashboard feedback

`dashboard.php` emits `admin_active` in the `DEVICES` JSON and as `data-admin` on each device card; `app.js` reads `card.dataset.admin === '1'` for the LOCK/WIPE branch. On a successful send, the admin warning `alert` runs before `pollForLockStatus` is called, so the warning precedes the poll. [confirmed]

`pollForLockStatus` polls `command_status.php?command_id=…` every 6s for up to 20 attempts (~120s) and distinguishes three terminal cases: `status === 'done'` → success alert; `status === 'failed'` → an admin-aware alert (if `result` contains "admin", prompt to grant Device Admin, else generic failure); attempts exceeded → a "no confirmation within 2 minutes" alert. `pending` and `sent` keep polling. The PHOTO path (`pollForPhoto` against `photo_result.php`), the RING plain-alert path, and `ping.php`'s `status=1` web-polling branch are unchanged. [confirmed]

The timing mismatch: a command the device misses on its first poll isn't re-delivered until 90s after `updated_at`, and the device only polls every 60s, so re-delivery can land near or after the dashboard's 120s cutoff, turning an eventual success into a misleading "no confirmation" alert. [possible: depends on poll alignment and whether `updated_at` advances on the `sent` update]

### command_status.php exposure

`command_status.php` takes `(int)$_GET['command_id']`, prepares `SELECT id, status, result FROM commands WHERE id=?`, and returns `{ok, status, result}`. It includes `db.php` and `functions.php` only — no `auth.php`, no session, no device-ownership check — and `command_id` is the auto-increment primary key, so any caller can iterate ids and read every command's status and result across all devices and users. The `result` field can carry device-specific failure text (e.g., admin-not-granted messages). The task accepts sequential ids for this app's context; the complete absence of auth is a broader exposure than that point alone, since `send_command.php` is session-gated. [confirmed: no auth include, no session check, sequential PK lookup]

### File map

<details>
<summary>Files changed (13)</summary>

- `api/command.php` — device poll endpoint; transaction + `SELECT … FOR UPDATE` + flip to `sent`, with a 90s `sent` retry clause. (new)
- `api/command_status.php` — unauthenticated `command_id` → status/result lookup for dashboard polling. (new)
- `api/send_command.php` — issue command; auth, device ownership, PIN verify, duplicate pending/sent guard. (new)
- `api/register.php` — register/re-register device; writes `admin_active` via `ON DUPLICATE KEY UPDATE`. (new)
- `api/ping.php` — device location push + web status poll; conditionally updates `admin_active` on each ping. (new)
- `api/migrations/add_admin_active.sql` — `ALTER TABLE devices ADD … admin_active TINYINT(1) NOT NULL DEFAULT 0`. (new)
- `api/migrations/run_migration.php` — manual migration runner. (new)
- `dashboard.php` — device cards with `data-admin`; `DEVICES` JSON includes `admin_active`. (new)
- `assets/app.js` — admin warning before LOCK/WIPE; `pollForLockStatus` for done/failed/timeout; existing PHOTO/RING paths preserved. (new)
- `flutter_app/lib/main.dart` — `_registerMainIsolateHandlers` adds `getAdminStatus` → `adminStatusResult` bridge. (new)
- `flutter_app/lib/screens/setup_screen.dart` — reads `isAdmin` via MethodChannel and passes `adminActive` to `Api.register`. (new)
- `flutter_app/lib/services/api.dart` — `register`/`ping` accept optional `adminActive`, serialized as `1`/`0`. (new)
- `flutter_app/lib/services/background_service.dart` — `_getAdminStatus` bridge invoked before each `Api.ping`. (new)

Full diff: `git -C .worktrees/fix-locking diff HEAD~1..HEAD`

</details>
</details>
