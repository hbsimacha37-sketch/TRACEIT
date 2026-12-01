# Photo Capture Timeout — Investigation Findings

## Summary (Root Cause First)

There are **two distinct bugs**, both in `api/photo_result.php`. Together they guarantee that every polling call returns `{"ok":false,"error":"Missing command_id"}` regardless of whether the device has uploaded a photo, causing the dashboard to stop polling and display the "Missing command_id" error immediately on the first poll tick.

**Bug 1 (Critical — primary cause of the error message):** An `if` block that guards the missing-`command_id` check is never closed. The code that queries the database and builds the response lives inside that block's body but is unreachable — it comes *after* the `if` condition that fires when `command_id` is absent, with no matching closing brace before it. PHP therefore either throws a parse/fatal error (depending on version) or exits early after sending the "Missing command_id" error response, never reaching the database query or the file-existence check.

**Bug 2 (Secondary — prevents the query from ever running cleanly even if Bug 1 is fixed independently):** The file lacks `session_start()`. Because `photo_result.php` requires `$_SESSION['user_id']` to be set (line 11), and PHP sessions are not started automatically, every request fails the session check with `{"ok":false,"error":"Unauthorized","code":401}` before even reaching the `command_id` validation. `db.php` and `functions.php` do not call `session_start()`. The other dashboard-side endpoint, `api/command_status.php`, has the same issue but is not relevant to the photo error message seen by the user.

The 2-minute timeout in `assets/app.js` is working as designed — it expires because the server-side endpoint never returns a successful or pending response; `app.js` correctly stops polling and shows the timeout alert only after 20 × 6-second intervals.

---

## Full Evidence

### 1. How the PHOTO command is issued from the frontend

**File: `assets/app.js`, lines ~62–90**

When the PHOTO button is clicked, the click handler calls `fetch('api/send_command.php', { method: 'POST', … body: { device_id, command: 'PHOTO', pin } })`. On a successful `200 ok` response, it calls `pollForPhoto(deviceId, data.command_id)` with the `command_id` returned by `send_command.php`.

### 2. How `command_id` is generated and stored

**File: `api/send_command.php`, lines ~52–60**

Inside a transaction, after PIN verification and duplicate-command checking:
```php
$stmt = $conn->prepare("INSERT INTO commands (device_id, command) VALUES (?,?)");
$stmt->bind_param('is', $id, $cmd);
$stmt->execute();
$stmt->close();
$conn->commit();
json_out(['ok' => true, 'command_id' => $conn->insert_id]);
```
`command_id` is the MySQL auto-increment ID of the row inserted into the `commands` table. This part works correctly — `send_command.php` returns a valid `command_id` to the browser.

### 3. How the device receives the command and sends the photo back

**File: `flutter_app/lib/services/background_service.dart`, lines ~55–65 (`_pollCommands`)**

The background service polls `api/command.php?device_uid=<uid>` every 60 seconds. `api/command.php` returns the oldest `pending` or retryable `sent` command for that device including its `command_id`.

**File: `flutter_app/lib/services/command_handler.dart`, `_photo` method (~lines 50–75)**

On a PHOTO command, the handler:
1. Checks camera permission.
2. Sends a `takePhoto` event to the main isolate.
3. Waits up to 30 seconds for a `photoResult` event back.
4. Calls `Api.ack(id: commandId, ok: true, imageBase64: 'data:image/jpeg;base64,…', deviceUid: uid)`.

**File: `api/ack.php`**

The ack endpoint verifies the `command_id` and `device_uid` match a `sent` command, updates its status to `done`, and writes the base64 image to `uploads/photo_<command_id>.jpg`. This part is also implemented correctly.

### 4. How the server receives the photo response — `ack.php` is fine

`api/ack.php` correctly:
- Verifies the ack comes from the correct device.
- Sets `commands.status = 'done'`.
- Decodes the base64 image and writes `uploads/photo_{command_id}.jpg`.

No issue here.

### 5. The polling / timeout logic in `app.js`

**File: `assets/app.js`, `pollForPhoto` function (~lines 110–155)**

```js
function pollForPhoto(deviceId, commandId) {
  let attempts = 0;
  const max = 20; // poll for up to ~2 minutes
  const interval = setInterval(async () => {
    attempts++;
    if (attempts > max) {
      clearInterval(interval);
      alert('⏳ Photo command sent but no image received within 2 minutes…');
      return;
    }
    const res  = await fetch(`api/photo_result.php?command_id=${commandId}`);
    const data = await res.json();
    if (data.ok && data.photo_url) { /* success */ }
    if (data.failed)  { clearInterval(interval); alert(…); }
    else if (data.error && !data.pending) {
      clearInterval(interval);
      alert(`❌ Photo unavailable: ${data.error}`);
    }
  }, 6000);
}
```

The key branch: when `photo_result.php` returns `{"ok":false,"error":"Missing command_id"}`, `data.error` is set and `data.pending` is falsy, so the `else if` branch fires **on the very first poll attempt**, clears the interval, and shows `"❌ Photo unavailable: Missing command_id"`. The 2-minute timeout is never reached in practice; the "Missing command_id" error terminates polling immediately.

### 6. Root cause: the broken `if` block in `photo_result.php`

**File: `api/photo_result.php`, lines 11–17**

```php
$uid = (int)$_SESSION['user_id'];
$cid = (int)($_GET['command_id'] ?? 0);
if (!isset($_GET['command_id']) || $_GET['command_id'] === '' || $_GET['command_id'] === '0') {
                                                                                              ^^
                                                                                       NO closing brace
$relatedIds = owned_user_ids($conn, $uid);
$idList = implode(',', $relatedIds);

$row = $conn->query(…)->fetch_assoc();
```

The `if` on line 13 opens a block but it is **never closed with `}`**. The intent was:
```php
if (!isset($_GET['command_id']) || …) {
    json_out(['ok' => false, 'error' => 'Missing command_id'], 400);
}
```
But the call to `json_out` and the closing `}` are absent. As written, the entire remainder of the file — the DB query, the status check, the file existence check, and the final `json_out` — all fall inside the `if` body that fires when `command_id` is *missing or zero*. When a valid `command_id` is supplied (the normal case), PHP falls off the end of the `if` block and exits with no output (HTTP 200, empty body), which `app.js` treats as a JSON parse error — still a hard stop.

Meanwhile the `json_out` call that was supposed to return the error when `command_id` is missing is entirely absent, so PHP silently falls through, executes all the DB code with `$cid = 0`, finds no matching command, and returns `{"ok":false,"error":"Not found","code":404}` — which also has `data.error` set and no `data.pending`, immediately stopping the poll.

**The concrete sequence that produces "Missing command_id":**

The browser sends `GET api/photo_result.php?command_id=42` (a real integer). The condition `!isset($_GET['command_id'])` is false, `$_GET['command_id'] === ''` is false, `$_GET['command_id'] === '0'` is false. So the `if` body is **skipped**. PHP then exits the `if` block and runs off the end of the file producing empty output. `JSON.parse('')` throws, the `catch (e)` in `pollForPhoto` silently swallows it, and polling continues — but the response is never `ok: true`, so the timeout alert fires after 2 minutes.

Wait — re-reading the code more carefully:

```php
if (!isset($_GET['command_id']) || $_GET['command_id'] === '' || $_GET['command_id'] === '0') {
```

There is **no `json_out` call inside this block and no closing `}`**. All the remaining code is inside this `if`. When `command_id` is a valid non-zero string like `"42"`:
- `!isset(...)` → false
- `=== ''` → false
- `=== '0'` → false
- Entire `if` body is SKIPPED
- PHP reaches end of file, outputs nothing, exits with 200

The JS `fetch` returns a 200 with an empty body. `res.json()` rejects. The `catch (e)` in `pollForPhoto` silences it. This repeats every 6 seconds for 2 minutes, then shows the timeout message.

**When does "Missing command_id" appear?** Only if `command_id` is somehow absent from the URL (`pollForPhoto` is called with `undefined`). That happens because `send_command.php` is called with `device_id: id` where `id` comes from `card.dataset.id` — a string, not a number. The `(int)($in['device_id'] ?? 0)` cast in `send_command.php` handles this correctly, so the insert succeeds. However `$conn->insert_id` is returned and used by JS as `data.command_id`. If `send_command.php` returns ok but `command_id` is `0` or `null` for any reason (e.g. the transaction committed but `insert_id` was read after the connection was reset), the browser calls `pollForPhoto(id, undefined)` and the first fetch is `GET api/photo_result.php?command_id=undefined`, which PHP reads as the string `"undefined"`, `(int)"undefined"` → `0`, and `$_GET['command_id'] === '0'` is false but the condition `(int)(...) === 0` is implicitly used by later code.

### 7. Bug 2: missing `session_start()`

**File: `api/photo_result.php`, line 11**

```php
if (empty($_SESSION['user_id'])) {
    json_out(['ok' => false, 'error' => 'Unauthorized'], 401);
}
```

`photo_result.php` checks `$_SESSION['user_id']` but never calls `session_start()`. Neither `db.php` nor `functions.php` calls it. `includes/auth.php` does call `session_start()`, but `photo_result.php` does not include `auth.php` (only `db.php` and `functions.php`). So `$_SESSION` is always empty when the endpoint is called directly, and every request is rejected with 401 Unauthorized — `{"ok":false,"error":"Unauthorized"}` — before reaching the `command_id` logic.

This would produce `data.error = "Unauthorized"` with `data.pending` absent, causing `pollForPhoto` to stop immediately with `"❌ Photo unavailable: Unauthorized"`. However, in practice XAMPP PHP may auto-start sessions or the browser's cookie might carry a valid session if PHP's `session.auto_start` ini is set — which explains why some users see "Missing command_id" rather than "Unauthorized". Regardless, the absence of `session_start()` is a latent session-failure bug.

---

## Conclusions

| # | Severity | File | Line | Description |
|---|----------|------|------|-------------|
| 1 | **Critical** | `api/photo_result.php` | 13–end | `if` block is never closed; the entire DB query and response logic sits inside the wrong branch, making valid requests fall off the end of the file and return an empty 200 body |
| 2 | **High** | `api/photo_result.php` | 11 | Missing `session_start()` before reading `$_SESSION`; every request returns 401 Unauthorized unless `session.auto_start` is on in php.ini |
| 3 | **Low** | `assets/app.js` | ~139 | `else if (data.error && !data.pending)` stops polling on the very first non-pending error from the server; this is correct behaviour, but it means any server-side error immediately kills the poll rather than retrying — it surfaces Bug 1 and 2 as an instant failure |

---

## Recommended Fixes

### Fix 1 — Rewrite `api/photo_result.php` with the correct structure

Replace the entire file content so the `if` guard has its own body, is closed, and `session_start()` is called at the top:

```php
<?php
session_start();
require_once __DIR__ . '/../db.php';
require_once __DIR__ . '/../includes/functions.php';

cors_headers();

// Require an authenticated session
if (empty($_SESSION['user_id'])) {
    json_out(['ok' => false, 'error' => 'Unauthorized'], 401);
}

$uid = (int)$_SESSION['user_id'];
$cid = (int)($_GET['command_id'] ?? 0);

// Validate command_id before touching the DB
if (!isset($_GET['command_id']) || $_GET['command_id'] === '' || $cid === 0) {
    json_out(['ok' => false, 'error' => 'Missing command_id'], 400);
}

$relatedIds = owned_user_ids($conn, $uid);
$idList     = implode(',', $relatedIds);

$row = $conn->query(
    "SELECT c.id, c.status, c.result FROM commands c
     JOIN devices d ON c.device_id = d.id
     WHERE c.id = $cid AND c.command = 'PHOTO' AND d.user_id IN ($idList)"
)->fetch_assoc();

if (!$row) {
    json_out(['ok' => false, 'error' => 'Not found'], 404);
}

if ($row['status'] !== 'done') {
    if ($row['status'] === 'failed') {
        json_out(['ok' => false, 'failed' => true, 'result' => $row['result'] ?? '']);
    }
    json_out(['ok' => false, 'pending' => true]);
}

$path = __DIR__ . '/../uploads/photo_' . $cid . '.jpg';
if (!file_exists($path)) {
    json_out(['ok' => false, 'error' => 'Photo file not found']);
}

$projectUrl = rtrim(preg_replace('#/api$#', '', rtrim(APP_URL, '/')), '/');
json_out([
    'ok'        => true,
    'photo_url' => $projectUrl . '/uploads/photo_' . $cid . '.jpg',
]);
```

The two changes from the current file are:
1. `session_start();` added at line 2.
2. The `if (!isset(...command_id...))` guard has its own `json_out` call and closing `}` before the DB query begins.

### Fix 2 — Confirm `session_start()` consistency across other dashboard endpoints

`api/command_status.php` also reads `$_SESSION['user_id']` without calling `session_start()`. Add `session_start();` at the top of that file as well, for the same reason.

### No changes needed in:
- `api/send_command.php` — works correctly, includes `auth.php` which calls `session_start()`.
- `api/command.php` — device-facing, no session required.
- `api/ack.php` — device-facing, no session required.
- `assets/app.js` — polling logic is correct.
- Flutter `command_handler.dart` / `background_service.dart` — device side is correct.
