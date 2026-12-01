# PHOTO Fix — Summary Report

**Gate verdict:** APPROVED (commit `584b522`, zero findings)

---

## 1. Root Cause

The break point was in `api/send_command.php`.

After the INSERT into the `commands` table, the code read `$conn->insert_id` **after** calling `$conn->commit()`. MySQLi resets `insert_id` to `0` when a transaction is committed, so the JSON response always returned `{"ok":true,"command_id":0}`.

`photo_result.php` explicitly rejects `command_id=0`, so every poll request was rejected immediately — the app waited the full timeout and then showed:

> ⏳ Photo command sent but no image received within 2 minutes.

RING, LOCK, WIPE, and GPS do not poll by `command_id`, so they were unaffected and kept working.

---

## 2. Changes Made

### File 1 — `api/send_command.php`

**Before (broken order):**
```php
$stmt->execute();
$stmt->close();
$conn->commit();                              // resets insert_id to 0
$newCmdId = (int)$conn->insert_id;           // always 0
json_out(['ok' => true, 'command_id' => $newCmdId]);
```

**After (fixed order, +2 lines / reorder):**
```php
$stmt->execute();
$newCmdId = (int)$conn->insert_id;           // captured BEFORE commit() — ≥ 1 on success
$stmt->close();
$conn->commit();
json_out(['ok' => true, 'command_id' => $newCmdId]);
```

The `(int)` cast ensures the value is a plain integer in the JSON body. On any INSERT failure the existing `catch` block fires before this line is reached.

---

### File 2 — `assets/app.js`

**Before:**
```js
if (data.ok) {
    pollForPhoto(id, data.command_id);   // command_id was 0 → polls always failed
}
```

**After (+1 line):**
```js
if (data.ok) {
    alert('✅ PHOTO command sent. It will execute within 60 seconds.');
    pollForPhoto(id, data.command_id);   // command_id is now a positive integer
}
```

The alert is synchronous, so polling starts only after the user dismisses it — matching the confirmation behaviour of RING and other commands. `data.command_id` is now a positive integer from the fixed PHP, so the poll lookup succeeds.

---

## 3. Why LOCK / RING / WIPE / GPS Are Unaffected

Only two files were touched in commit `584b522`. The JS branches for LOCK, RING, WIPE, and GPS were not modified at all — the new alert and the `pollForPhoto` call sit inside the `if (data.ok)` block that is reached only when the response type is `photo`. All other command paths exit that block before this code and continue to their own unchanged handlers. No PHP files other than `send_command.php` were modified. No database schema changed.

---

## 4. How to Verify the Fix

The fix is **server-side only** (PHP + JS served from XAMPP). No APK rebuild is required.

**Steps:**

1. Make sure XAMPP Apache is running and the updated `send_command.php` and `assets/app.js` are in place under `C:\xampp\htdocs\TRACEIT`.
2. Open the TRACEIT dashboard in a browser and log in.
3. Select the target device.
4. Click **Take Photo**.
5. **Expected:** A confirmation alert appears — `✅ PHOTO command sent. It will execute within 60 seconds.` — dismiss it.
6. Within 60 seconds (device must be online with the app running in the foreground or background), the photo should appear on the dashboard.
7. As a quick sanity check without a device, open browser DevTools → Network, trigger the PHOTO command, and confirm the response from `api/send_command.php` contains `"command_id"` with a value greater than 0 (e.g. `{"ok":true,"command_id":47}`). If it shows `0`, the file was not saved correctly.

No Flutter rebuild, no Play Store upload, and no database migration is needed.
