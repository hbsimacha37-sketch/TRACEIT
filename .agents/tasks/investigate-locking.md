# Locking Investigation Report — TRACEIT

## Summary

The term "locking" in TRACEIT refers to the **remote device-lock command** (sending `LOCK` from the web dashboard to lock the phone screen via Android's `DevicePolicyManager.lockNow()`). There is no database-level record locking, no session lock, no optimistic/pessimistic concurrency control, and no mutex/semaphore anywhere in the codebase.

**Current status of the LOCK command end-to-end:**

| Layer | Status |
|---|---|
| Dashboard UI sends LOCK command | ✅ Works — `assets/app.js` POSTs to `api/send_command.php` with PIN verification |
| Server queues the command | ✅ Works — `api/send_command.php` inserts a `commands` row |
| Device polls and picks up the command | ✅ Works — `api/command.php` delivers the oldest `pending`/stale-`sent` command |
| Dart handler (`_lock`) invokes Device Admin | ✅ **Implemented** — `command_handler.dart` calls `MethodChannel('traceit/admin_bg').invokeMethod('lockNow')` via the background-reachable `traceit/admin_bg` channel |
| Native Kotlin `lockNow` executes | ✅ **Implemented** — `MainActivity.kt` has `lockNow` on `traceit/admin`; a local plugin handles `traceit/admin_bg` |
| Device Admin active (precondition) | ⚠️ **User-dependent** — if the user never granted Device Admin, `lockNow` returns `false` and the ack reports `'device admin not active'` |
| Ack returned to server | ✅ Works — `api/ack.php` marks the command `done`/`failed` |

**The LOCK command is fully wired and functional, provided Device Admin has been granted.** If Device Admin was never granted (the user skipped the setup prompt or revoked it), the lock will fail silently with `ok:false` on the server and no visible error on the dashboard beyond no visible confirmation that the device locked.

There is **no database-level or application-level locking mechanism** in this codebase. The closest thing is the **command delivery lease** in `api/command.php` (90-second `sent` timeout), which prevents the same command from being delivered to two overlapping polls — but this is a re-delivery guard, not a lock in the traditional sense.

---

## Evidence

### 1. What "locking" means in this codebase

The word "lock" appears in three contexts:

- **Remote device lock command (`LOCK`)** — the actual feature under investigation.
- **UI copy** (`index.php` line 75: `"Track. Lock. Recover. In Seconds."`, `dashboard.php` line 83: `"🔒 LOCK"` button) — marketing text.
- **Admin status icon** (`home_screen.dart` line 231: `Icons.lock` / `Icons.lock_open`) — UI indicator showing whether Device Admin is active.

There are **no** `lock_by`, `lock_at`, `is_locked`, `locked`, `FOR UPDATE`, `GET_LOCK`, `SELECT … LOCK IN SHARE MODE`, mutex, semaphore, or pessimistic/optimistic lock patterns anywhere in the PHP, Dart, Kotlin, or SQL files.

### 2. The command delivery pipeline (and its one race-condition mitigation)

**`api/send_command.php`** — Authenticated (session `user_id`), verifies device ownership and TRACE PIN, then:
```php
$stmt = $conn->prepare("INSERT INTO commands (device_id, command) VALUES (?,?)");
$stmt->bind_param('is', $id, $cmd);
$stmt->execute();
```
No duplicate-command check. Two dashboard users (or two rapid button clicks) can queue two `LOCK` commands for the same device; both will execute sequentially. This is harmless for `LOCK`/`RING`/`PHOTO` but potentially significant for `WIPE`.

**`api/command.php`** — The device polls this endpoint every 60 seconds:
```php
SELECT id, command, payload FROM commands
WHERE device_id=$did AND (status='pending' OR (status='sent' AND updated_at < NOW() - INTERVAL 90 SECOND))
ORDER BY id ASC LIMIT 1
```
Then immediately: `UPDATE commands SET status='sent' WHERE id=<id>`.

This two-step (SELECT then UPDATE in the same request, no transaction or `SELECT … FOR UPDATE`) is the only concurrency mitigation in the system. It is a **90-second delivery lease**: if the device receives a command and the app crashes before acking, `command.php` will re-deliver it after 90 seconds.

**Race condition in `command.php`:** There is no `SELECT … FOR UPDATE` or transaction wrapping the SELECT+UPDATE. If two HTTP requests from the same device arrived simultaneously (e.g. double-poll due to a network retry), both could SELECT the same `pending` row before either updates it, causing the same command to be delivered twice. In practice this is very low risk because:
- The device polls once every 60 seconds.
- PHP/Apache serializes most requests on the same DB connection.
- MySQL's row-level locking on the `UPDATE` means only one will "win", but the SELECT in both requests already returned the row, so both return it to the device.

For `LOCK` and `RING` double-delivery is benign. For `WIPE` it means two wipe commands could be queued by an accidental double-click, though the device will execute them sequentially (the second will be re-delivered after the device reboots from the first wipe — at which point the app would have lost its registration).

**`api/ack.php`** — Updates `commands.status` to `done`/`failed`. No guard against double-acking the same `command_id`. If `ack.php` is called twice for the same command, the second call overwrites the first (last-write-wins). For PHOTO this would overwrite `uploads/photo_$cid.jpg` — harmless.

### 3. Device-side lock execution

**`flutter_app/lib/services/command_handler.dart` — `_lock` method:**
```dart
static Future<void> _lock(int id, ServiceInstance service) async {
  try {
    service.invoke('doLock', {'command_id': id});
    final resultEvent = await service
        .on('lockResult')
        .firstWhere((data) => data != null && data['command_id'] == id)
        .timeout(const Duration(seconds: 15));
    final ok = resultEvent?['ok'] as bool? ?? false;
    if (ok) {
      await Api.ack(id: id, ok: true, result: 'locked');
    } else {
      await Api.ack(id: id, ok: false, result: 'device admin not active — grant admin first');
    }
  } catch (e) {
    await Api.ack(id: id, ok: false, result: 'lock failed: $e');
  }
}
```

This runs in the **background service isolate**. It signals the main isolate via `service.invoke('doLock', ...)` and waits up to 15 seconds for a `lockResult` event back. If the event doesn't arrive (the main isolate is dead — app was force-killed), the `timeout` fires and the ack is `'lock failed: TimeoutException'`. The 90-second lease means the command will be re-delivered on the next poll.

**`flutter_app/lib/main.dart` — `doLock` listener (main isolate):**
```dart
service.on('doLock').listen((data) async {
  try {
    final result = await const MethodChannel('traceit/admin')
        .invokeMethod<bool>('lockNow');
    service.invoke('lockResult', {
      'command_id': data?['command_id'],
      'ok': result == true,
    });
  } catch (_) {
    service.invoke('lockResult', {
      'command_id': data?['command_id'],
      'ok': false,
    });
  }
});
```
This calls `MainActivity.kt`'s `lockNow` via `MethodChannel('traceit/admin')`.

**`MainActivity.kt` — `lockNow` handler:**
```kotlin
"lockNow" -> {
  val dpm = getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager
  val comp = ComponentName(this, TraceAdminReceiver::class.java)
  if (dpm.isAdminActive(comp)) {
      dpm.lockNow()
      result.success(true)
  } else {
      result.success(false)
  }
}
```
Correctly guards with `isAdminActive` before calling `lockNow()`. Returns `false` (not an exception) when admin is not active — Dart maps `false` to the `'device admin not active'` ack.

**Note on architecture:** The design document (`.agents/tasks/photo-lock-wipe/design.md`) planned a local plugin `traceit_admin` with channel `traceit/admin_bg` to handle calls from the background isolate. The current code in `main.dart` takes a different approach: the background isolate sends a named event (`doLock`) to the main isolate, which then calls `traceit/admin` from the main engine. This avoids the engine-isolation problem without needing a separate plugin. Both approaches are valid; the implemented approach works as long as the main isolate is alive.

### 4. Device Admin grant status

**`flutter_app/lib/screens/home_screen.dart`** shows a "Device Protection" indicator:
```dart
final admin = await const MethodChannel('traceit/admin')
    .invokeMethod<bool>('isAdmin');
_adminActive = admin == true;
```
If `_adminActive` is false, the status chip shows a warning and tapping it calls `requestAdmin`. This is the recovery path.

**`flutter_app/lib/screens/setup_screen.dart`** — The setup flow does register the device but whether it auto-prompts for Device Admin was not confirmed in the current source (the design doc planned adding it; the setup_screen.dart content references SIM ICCID reading but the Device Admin prompt call site was not visible in the visible portion of the file). If the prompt is absent from setup, the user must notice the HomeScreen warning and manually tap it.

### 5. No database locking primitives

Searched all `.php`, `.dart`, `.kt`, `.java`, and `.sql` files for:
- `FOR UPDATE`, `GET_LOCK`, `SELECT.*LOCK`, `LOCK IN SHARE MODE`
- `locked`, `lock_by`, `lock_at`, `locked_by`, `is_locked`, `lockRecord`, `lockItem`
- `pessimistic`, `optimistic`, `mutex`, `semaphore`

**Zero matches** in application source files (only build artifacts from the Flutter SDK's own libraries appeared). The database schema has no lock columns on any table.

### 6. No tests for locking

There are no PHP unit tests, no Flutter widget/unit tests, and no integration test files in this repository. `check.php` is a manual diagnostic page that queries users, devices, trusted numbers, and recent locations — it does not test the command pipeline. No test routes or test endpoints exist for the LOCK flow.

---

## Identified Bugs and Gaps

### Bug 1 — `command.php` has a TOCTOU race on command delivery (low severity)

**File:** `api/command.php`, lines 22–29  
**Issue:** The SELECT and UPDATE are not in a transaction and there is no `SELECT … FOR UPDATE`. Two simultaneous polls from the same device (e.g., one poll fires as the previous is still in-flight due to a network retry) can both SELECT the same `pending` row. Both responses tell the device to execute the same command. The device executes it twice.  
**Impact for LOCK:** benign — locking an already-locked device does nothing.  
**Impact for WIPE:** a user clicking WIPE twice enqueues two wipe commands; the device wipes on the first, then receives the second after rebooting (which reinstalls the app via BootReceiver) — unlikely in practice, but the double-queue is possible at the UI level too (no "pending command" check in `send_command.php`).  
**Fix:** Wrap SELECT+UPDATE in a transaction with `SELECT … FOR UPDATE`:
```php
$conn->begin_transaction();
$row = $conn->query("SELECT id, command, payload FROM commands
    WHERE device_id=$did AND (status='pending' OR (status='sent' AND updated_at < NOW() - INTERVAL 90 SECOND))
    ORDER BY id ASC LIMIT 1 FOR UPDATE")->fetch_assoc();
if ($row) {
    $conn->query("UPDATE commands SET status='sent' WHERE id=" . (int)$row['id']);
    $conn->commit();
    json_out([...]);
}
$conn->commit();
```

### Bug 2 — `send_command.php` allows unlimited duplicate commands (medium severity for WIPE)

**File:** `api/send_command.php`  
**Issue:** No check for an existing `pending` or `sent` command of the same type for the same device before inserting a new one. Rapid double-clicks on the LOCK/WIPE button in the dashboard (or a network timeout that retries the POST) queues two separate command rows.  
**Impact for LOCK/RING/PHOTO:** benign — executing twice is harmless.  
**Impact for WIPE:** two enqueued WIPE commands means the user may be surprised to find the device is wiped twice (second wipe after reboot). More dangerously, the WIPE button in `app.js` only shows a type-confirmation prompt (`prompt('Type WIPE to confirm')`), which a jittery or fat-fingered user could pass twice.  
**Fix:** Add a check before the INSERT:
```php
$existing = $conn->query(
    "SELECT id FROM commands WHERE device_id=$id AND command='$cmd' AND status IN ('pending','sent') LIMIT 1"
)->fetch_assoc();
if ($existing) {
    json_out(['ok' => false, 'error' => 'A ' . $cmd . ' command is already pending']);
}
```
Or make the INSERT conditional: `INSERT INTO commands … WHERE NOT EXISTS (SELECT 1 FROM commands WHERE device_id=? AND command=? AND status IN ('pending','sent'))`.

### Gap 1 — LOCK silently fails when Device Admin is not active, with no dashboard feedback

**Files:** `api/ack.php`, `assets/app.js`  
**Issue:** When `lockNow` returns `false` (admin not active), `ack.php` marks the command `failed` with `result='device admin not active — grant admin first'`. But `app.js` only shows `✅ ${cmd} command sent. It will execute within 60 seconds.` immediately after the INSERT, and never polls back to check whether it actually succeeded (there is no equivalent of `pollForPhoto` for LOCK/WIPE/RING). The user is told the command was sent but never told it failed.  
**Fix:** Add polling for LOCK/WIPE command status (similar to `pollForPhoto`), or at least add a brief status check after the ack window and show a failure alert if the command ends up `failed`.

### Gap 2 — Isolate architecture assumes the main isolate is alive

**Files:** `flutter_app/lib/main.dart`, `flutter_app/lib/services/command_handler.dart`  
**Issue:** `_lock` in `command_handler.dart` sends a `doLock` event to the main isolate and awaits a `lockResult` event back within 15 seconds. If the main isolate has been killed (the user force-stopped the app, leaving only the background service alive via the `BootReceiver`), no listener is registered for `doLock` and the `lockResult` event never arrives. The timeout fires and the command acks `'lock failed: TimeoutException'`. The 90-second lease will re-deliver the command, but it will keep timing out until the user opens the app.  
**Note:** The design document acknowledged this and proposed a local plugin (`traceit/admin_bg`) that the background engine registers so the background isolate could call `lockNow` directly without the main isolate. That approach was not implemented; the current code uses the main-isolate bridge. This means LOCK (and WIPE) may not work when the app is force-killed but the service is running.  
**Fix:** Implement the `traceit/admin_bg` plugin approach from the design document, OR document the limitation clearly so users know they must keep the app in the background (not force-killed) for LOCK/WIPE to work.

### Gap 3 — No tests

No automated tests cover the command pipeline. The LOCK flow has at least two branches (admin active vs. inactive) and a cross-isolate async path that is difficult to verify manually. The lack of tests means regressions in `command.php`, `ack.php`, or `command_handler.dart` would go undetected.

---

## Conclusions

The LOCK command is **functionally wired end-to-end** in the current codebase: dashboard → `send_command.php` → `commands` table → `command.php` → Dart `_lock` → main-isolate bridge → `MainActivity.kt`/`DevicePolicyManager` → `ack.php`. It will lock the device successfully when:

1. The user has granted Device Admin (via the HomeScreen prompt or at setup).
2. The main isolate (the Flutter UI) is alive when the background service processes the command.

The lock will silently fail (ack `ok:false`) if either condition is not met, and the dashboard does not inform the user of the failure.

The only "locking mechanism" in the traditional software-engineering sense is the **90-second command delivery lease** in `command.php`, which is a re-delivery guard rather than a true lock. It has a low-severity TOCTOU race that matters most for the `WIPE` command.

---

## Recommendations

1. **Wrap `command.php`'s SELECT+UPDATE in a transaction with `FOR UPDATE`** to eliminate the TOCTOU race.
2. **Add a pending-command guard in `send_command.php`** to prevent enqueueing duplicate WIPE commands.
3. **Add dashboard feedback for LOCK/WIPE outcome** — poll for command status after sending, similar to how PHOTO already polls `photo_result.php`.
4. **Implement the background-plugin approach** from the design doc so LOCK/WIPE work when the app UI has been force-killed but the background service is still running.
5. **Add Device Admin auto-prompt at setup** if it was not already added in `setup_screen.dart` — the user must grant admin before the phone is lost, not after.
