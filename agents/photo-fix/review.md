# Photo Fix Review — commit 584b522

## Scope

Commit `584b522` modifies exactly two files: `api/send_command.php` (+2 lines) and `assets/app.js` (+1 line). No Flutter files, no other PHP endpoints, no DB schema changes.

---

## Finding 1 — Primary bug (send_command.php) ✅ FIXED

**Root cause confirmed by plan:** `$conn->insert_id` was read *after* `$conn->commit()`, which resets it to 0 in MySQLi. The fix captures the ID immediately after `$stmt->execute()`:

```php
// send_command.php line 76
$newCmdId = (int)$conn->insert_id;   // capture BEFORE commit() resets insert_id to 0
$stmt->close();
$conn->commit();
json_out(['ok' => true, 'command_id' => $newCmdId]);
```

The commit path is unambiguous: there is exactly one `execute()` for the INSERT (line 76), one capture of `insert_id` (also line 76), one `commit()` (line 79), and one `json_out` (line 81). `(int)` cast ensures the value is a plain integer in the JSON response body.

The dup-guard early-exit path (line 68) calls `commit()` without an INSERT and returns `ok: false` — the JS `if (data.ok)` gate correctly prevents `pollForPhoto` from being called in that case.

---

## Finding 2 — JS alert placement (assets/app.js) ✅ CORRECT

The alert is inserted at line 81, inside the `if (data.ok)` block, before `pollForPhoto(id, data.command_id)` at line 82. `data.command_id` is now a positive integer (from the fixed PHP), so `pollForPhoto` receives the correct ID. The alert is synchronous and blocking, so polling starts only after the user dismisses it — consistent with the plan's intent and with how the other non-PHOTO commands already surface their confirmation.

---

## End-to-end pipeline check

| Stage | Verified |
|---|---|
| Dashboard JS sends POST to `send_command.php` with `device_id`, `command`, `pin` | ✅ unchanged |
| `send_command.php` returns `{"ok":true,"command_id":NNN}` with NNN > 0 | ✅ fixed |
| JS calls `pollForPhoto(id, NNN)` | ✅ correct |
| `pollForPhoto` GETs `api/photo_result.php?command_id=NNN` | ✅ unchanged |
| `photo_result.php` rejects `command_id=0` and accepts NNN > 0 | ✅ unchanged |
| `photo_result.php` looks up `commands.id = NNN` scoped to session user | ✅ unchanged |
| File path `uploads/photo_{NNN}.jpg` matches what `ack.php` writes | ✅ unchanged |

---

## Unimplemented plan items (Plan steps 3)

Plan step 3 (runtime-configurable ngrok URL in Flutter) was not implemented in this commit. The plan listed it as an optional UX improvement with its own rebuild requirement, not as a correctness fix for the reported failure. Its absence does not block photo functionality.

---

## No new issues introduced

- No unrelated files touched.
- No working commands (RING, LOCK, WIPE, GPS) affected — their JS branches are unchanged.
- No syntax errors: PHP closes all braces, JS alert string uses correct single-quote escaping.
- No logic inversions: `(int)$conn->insert_id` after `execute()` will be ≥ 1 on success (AUTO_INCREMENT), 0 only on failure, which would already throw an exception caught by the `catch` block.
