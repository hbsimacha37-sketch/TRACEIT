# Implementation Plan — Fix three remaining medium-severity issues

Scope: three medium findings from `fix-locking/review.md` (issues 1–3). All three are
**PHP-only changes**; **no migration is required** (deliberate — see Decisions). Work directly
in `c:\xampp\htdocs\TRACEIT`. The `commands`/`devices` schema already has every column the
fixes use (`status` enum, `created_at`, `updated_at`, `device_id` index); verified live.

PHP CLI: `C:\xampp\php\php.exe`. MySQL CLI: `C:\xampp\mysql\bin\mysql.exe -u root traceit`.

## Key decisions (open points resolved)

**Issue 3 expiry semantics — decided by tracing the `pending`→`sent`→`done` flow:**
- `send_command.php` inserts `pending` → `command.php` flips to `sent` (and re-delivers a
  `sent` row whose `updated_at < NOW()-90s` — the retry) → `ack.php` sets `done`/`failed`+`result`.
- **Timeout length: 5 minutes (300s).** Grounded in the real timings: device polls every 60s
  (`PING_INTERVAL`), the retry re-delivers after 90s, the dashboard polls for ~120s. An online
  device acks within ~1–2 min, so 300s never prematurely expires a live command, while a truly
  stuck (offline/force-killed) command releases its slot after 5 min.
- **Stale status transition: `pending` OR `sent` → `failed`**, `result = 'expired: no
  acknowledgement within 5 minutes'`. Covers both stuck cases (a device offline from issue
  stays `pending`; a device that polled once then died stays `sent`). The `failed` enum value
  already exists.
- **Timestamp basis: `created_at`** (NOT `updated_at`). `created_at` has no `ON UPDATE`, so it is
  stable; `updated_at` is reset on every retry re-delivery, so it would never age past the
  timeout while the device keeps polling. `created_at` measures wall-clock time since the user
  issued the command — exactly "how long until I can re-issue."
- **command.php's 90s retry is REUSED, not replaced.** It and the 5-min expiry use different
  timestamps (`updated_at` vs `created_at`), so they do not conflict: a command can be
  re-delivered by the retry every ~90s (resetting `updated_at`) and still expire when `created_at`
  is >5 min old. Keeping the retry preserves redelivery for a force-killed-then-restarted device.
- **Where the expiry lives: `send_command.php` only** (where the duplicate guard blocks), inside
  the Issue-2 transaction, as an `UPDATE … WHERE status IN ('pending','sent') AND created_at <
  NOW()-300s` run **before** the dup `SELECT … FOR UPDATE`. `command.php` is **not changed**
  (changing it would expire a command a restarted device would still redeliver, and the dashboard
  already handles its own 2-min timeout). `app.js` is **not changed**.

**Issue 2 atomicity — transactional pattern, deliberately NO unique index / NO migration.**
Reuse `command.php`'s pattern (`begin_transaction` → `SELECT … FOR UPDATE` after `LIMIT` →
`INSERT` → `commit`/`rollback`). Under InnoDB REPEATABLE READ (XAMPP default) the `device_id`
index gives next-key/gap locks that serialize concurrent same-device sends, so two sends cannot
both pass the check. A plain `UNIQUE(device_id, command)` is **rejected**: it would block
legitimate re-issuing after a `done`/`failed` command (the app re-issues after completion). MySQL
lacks partial indexes, so the only correct DB-level form would be a generated-column unique
index — extra schema complexity for marginal benefit over the proven transactional pattern.

**Issue 1 — `command_status.php` auth + ownership.** Add `includes/auth.php` (same gate as
`send_command.php`) and enforce ownership in the query (`JOIN devices` + `d.user_id IN (owned
set)`), so a non-owner gets a uniform 404 (no cross-user existence leak). To guarantee the two
endpoints agree on ownership, extract the normalized-phone sibling logic into a shared helper
`owned_user_ids()` in `includes/functions.php` and use it in both `send_command.php` and
`command_status.php`.

---

## Items

- [ ] 1. Add the `owned_user_ids($conn, $uid)` helper to `includes/functions.php`.
      New function returning the de-duplicated array of user IDs that share the caller's
      normalized phone (last-9-digits suffix) — i.e. the accounts allowed to act on the caller's
      devices. Always includes `$uid` itself. This is the exact inline logic currently in
      `send_command.php` (lines 24–37) and `dashboard.php` (lines 9–18); extracting it guarantees
      the auth endpoints stay consistent. Place it after `normalize_phone()`.
      Files: `includes/functions.php`
      Verify: `C:\xampp\php\php.exe -l includes\functions.php` → "No syntax errors detected".

- [ ] 2. (Issue 1) Gate `api/command_status.php` with auth + device ownership.
      Add `require_once __DIR__ . '/../includes/auth.php';` immediately after the `db.php`
      require (matching `send_command.php`'s include order: db → auth → functions). Replace the
      `SELECT id, status, result FROM commands WHERE id=?` with a JOIN that also enforces
      ownership: `SELECT c.status, c.result FROM commands c JOIN devices d ON d.id = c.device_id
      WHERE c.id = ? AND d.user_id IN ($idList)`, where `$idList` comes from
      `owned_user_ids($conn, (int)$_SESSION['user_id'])`. A non-owner (or non-existent id) returns
      the existing 404 "Not found"; an owner gets `{ok, status, result}` unchanged.
      Depends on: item 1 (helper).
      Files: `api/command_status.php`
      Verify: `C:\xampp\php\php.exe -l api\command_status.php` → no syntax errors. Unauthenticated
      request returns a 302 redirect to `/TRACEIT/index.php` (the auth gate), not a 200 JSON:
      `Invoke-WebRequest "http://localhost/TRACEIT/api/command_status.php?command_id=1" -MaximumRedirection 0`
      (expect 302 / login page). Authenticated request for another user's `command_id` returns 404
      (ownership-enforced query yields no row); for the caller's own command_id returns 200 +
      status. Code-path proof (always available): the `JOIN … AND d.user_id IN ($idList)` clause
      excludes any command whose `device.user_id` is not in the caller's owned set.

- [ ] 3. (Issue 1 consistency) Replace the inline related-ids block in `api/send_command.php`
      with a call to `owned_user_ids()`.
      Replace lines 24–37 (the `$userPhone`/`$digits`/`$suffix`/`$likePattern`/`$relatedIds`/`if
      ($suffix)`/`array_unique` block, ending at `$idList = implode(',', $relatedIds);`) with:
      `$relatedIds = owned_user_ids($conn, $uid);` then `$idList = implode(',', $relatedIds);`.
      Behavior-preserving (the helper returns the same array). Keeps `send_command.php`'s
      ownership rule identical to `command_status.php`'s.
      Depends on: item 1 (helper).
      Files: `api/send_command.php`
      Verify: `C:\xampp\php\php.exe -l api\send_command.php` → no syntax errors. Existing
      device-ownership behavior unchanged (a normal same-user send still succeeds; a foreign
      device still 404s).

- [ ] 4. (Issues 2 + 3) Make the duplicate guard in `api/send_command.php` atomic and add the
      sent/pending expiry, in one transaction.
      Replace the block from `// Block duplicate pending/sent commands of the same type` through
      the final `json_out(['ok' => true, 'command_id' => $conn->insert_id]);` with a
      `begin_transaction()`/`try`/`commit`/`catch … rollback` block that, in order: (a) runs the
      expiry `UPDATE commands SET status='failed', result=? WHERE device_id=? AND command=? AND
      status IN ('pending','sent') AND created_at < NOW() - INTERVAL 300 SECOND` (bind
      `'sis'`, `$expiredMsg='expired: no acknowledgement within 5 minutes'`, `$id`, `$cmd`); (b)
      runs the dup check `SELECT id FROM commands WHERE device_id=? AND command=? AND status IN
      ('pending','sent') LIMIT 1 FOR UPDATE` (`FOR UPDATE` after `LIMIT`, as in `command.php`);
      (c) on a hit, closes the stmt, commits, and returns the existing "already pending"
      error; (d) on no hit, `INSERT INTO commands (device_id, command) VALUES (?,?)`, closes,
      commits, and returns `{ok, command_id}`; (e) on any exception, `rollback()` and return
      `{ok:false, error:'db error'}`. This matches `command.php`'s transactional style exactly.
      Depends on: nothing (independent of items 1–3; same file as item 3 but a different region).
      Files: `api/send_command.php`
      Verify: `C:\xampp\php\php.exe -l api\send_command.php` → no syntax errors. Code inspection:
      `begin_transaction` wraps the expiry `UPDATE` + `SELECT … FOR UPDATE` + `INSERT`, with
      `commit`/`rollback` (atomic check-then-insert, matching `command.php`). Stale-`sent`
      re-issue: in MySQL, simulate the exact SQL —
      `INSERT INTO commands (device_id, command, status, created_at) VALUES (<did>, 'LOCK', 'sent', NOW() - INTERVAL 10 MINUTE);`
      then run the expiry UPDATE above for that `<did>`/`'LOCK'`, then
      `SELECT id, status, result FROM commands WHERE device_id=<did> AND command='LOCK';`
      (expect the row is now `failed` with the expiry `result`) and
      `SELECT id FROM commands WHERE device_id=<did> AND command='LOCK' AND status IN ('pending','sent') LIMIT 1;`
      (expect empty → the dup guard no longer blocks). Use a real `<did>` from
      `SELECT id FROM devices LIMIT 1;`.

- [ ] 5. Final whole-change verification (no migration to run).
      Confirm no schema change was needed and the columns the fixes use exist:
      `C:\xampp\mysql\bin\mysql.exe -u root traceit -e "SHOW COLUMNS FROM commands LIKE 'created_at'; SHOW COLUMNS FROM commands LIKE 'status'; SHOW COLUMNS FROM commands LIKE 'updated_at'; SHOW INDEX FROM commands;"`
      (expect `created_at` datetime without `ON UPDATE`, `updated_at` datetime with `ON UPDATE
      CURRENT_TIMESTAMP`, `status` enum('pending','sent','done','failed'), and the existing
      `device_id` key — no new indexes). Lint every changed file:
      `C:\xampp\php\php.exe -l includes\functions.php`, `api\command_status.php`,
      `api\send_command.php` (all "No syntax errors detected"). Confirm `command.php`,
      `ack.php`, `dashboard.php`, and `assets/app.js` are unchanged (not in scope).

## Digest

### `includes/functions.php` (item 1)
- Block to add (after `normalize_phone()`, before `send_sms()`):
  ```php
  function owned_user_ids($conn, $uid) {
      $uid = (int)$uid;
      $userPhone = $conn->query("SELECT phone FROM users WHERE id=$uid")->fetch_assoc()['phone'] ?? '';
      $digits = preg_replace('/\D+/', '', $userPhone);
      $suffix = strlen($digits) >= 9 ? substr($digits, -9) : $digits;
      $relatedIds = [$uid];
      if ($suffix) {
          $likePattern = $conn->real_escape_string('%' . $suffix);
          $res = $conn->query("SELECT id FROM users WHERE phone LIKE '$likePattern'");
          while ($row = $res->fetch_assoc()) {
              $relatedIds[] = (int)$row['id'];
          }
      }
      return array_unique($relatedIds);
  }
  ```
- Test covering it: none (no test infra). Verified by `php -l` + live HTTP/SQL checks in items 2–4.
- Verified today: `php -l` on `api/send_command.php` passes; the inline logic this extracts is
  confirmed identical in `send_command.php` (lines 24–37) and `dashboard.php` (lines 9–18).

### `api/command_status.php` (item 2)
- Full replacement (currently ~24 lines; new version):
  ```php
  <?php
  require_once __DIR__ . '/../db.php';
  require_once __DIR__ . '/../includes/auth.php';
  require_once __DIR__ . '/../includes/functions.php';

  cors_headers();

  $command_id = (int)($_GET['command_id'] ?? 0);
  if (!$command_id) {
      json_out(['ok' => false, 'error' => 'Missing command_id'], 400);
  }

  // Auth (same as send_command.php) + ownership: only return status for a command whose
  // device belongs to the caller (or a sibling account sharing the normalized phone).
  $uid = (int)$_SESSION['user_id'];
  $ownedIds = owned_user_ids($conn, $uid);
  $idList = implode(',', $ownedIds);

  $stmt = $conn->prepare(
      "SELECT c.status, c.result
       FROM commands c JOIN devices d ON d.id = c.device_id
       WHERE c.id = ? AND d.user_id IN ($idList)"
  );
  $stmt->bind_param('i', $command_id);
  $stmt->execute();
  $row = $stmt->get_result()->fetch_assoc();
  $stmt->close();

  if (!$row) {
      json_out(['ok' => false, 'error' => 'Not found'], 404);
  }

  json_out([
      'ok'     => true,
      'status' => $row['status'],
      'result' => $row['result'],
  ]);
  ```
- `auth.php` redirects to `APP_URL.'/index.php'` on empty `$_SESSION['user_id']` (verified);
  `db.php`→`config.php` already calls `session_start()`. Include order matches `send_command.php`.
- Test covering it: none. Verified by `php -l` + unauthenticated 302 check + not-owned 404 check.
- Verified today: only caller is `assets/app.js` `pollForLockStatus` (grep-confirmed);
  `dashboard.php` includes `auth.php` (line 4) so the polling fetch carries a valid session →
  adding auth does not break the dashboard.

### `api/send_command.php` (items 3 + 4)
- Item 3 — replace lines 24–37 (the `$uid = …;` … `$idList = implode(',', $relatedIds);`
  block, i.e. everything between `$uid = (int)$_SESSION['user_id'];` and the `$d = $conn->query`
  line) with:
  ```php
  $uid = (int)$_SESSION['user_id'];

  // Verify device belongs to this user or any account with the same normalized phone
  $relatedIds = owned_user_ids($conn, $uid);
  $idList = implode(',', $relatedIds);

  $d = $conn->query("SELECT * FROM devices WHERE id=$id AND user_id IN ($idList)")->fetch_assoc();
  ```
  (keeps the existing `$d = …` line; only the related-ids computation above it is replaced).
- Item 4 — replace the block from `// Block duplicate pending/sent commands of the same type`
  (currently `prepare("SELECT id FROM commands WHERE device_id=? AND command=? AND status IN
  ('pending','sent') LIMIT 1")`) through the final
  `json_out(['ok' => true, 'command_id' => $conn->insert_id]);` with:
  ```php
  // Block duplicate pending/sent commands of the same type. Transaction + SELECT ... FOR UPDATE
  // (FOR UPDATE after LIMIT, as in api/command.php) so two concurrent sends cannot both pass the
  // check and double-insert. A 5-minute expiry first clears any stuck pending/sent row.
  $conn->begin_transaction();
  try {
      // Expiry: a command not acknowledged within 5 minutes is failed and releases the slot.
      // Uses created_at (stable; command.php's 90s retry uses updated_at, so they don't conflict).
      $exp = $conn->prepare(
          "UPDATE commands SET status='failed', result=?
           WHERE device_id=? AND command=? AND status IN ('pending','sent')
           AND created_at < NOW() - INTERVAL 300 SECOND"
      );
      $expiredMsg = 'expired: no acknowledgement within 5 minutes';
      $exp->bind_param('sis', $expiredMsg, $id, $cmd);
      $exp->execute();
      $exp->close();

      // Any remaining pending/sent row is fresh and blocks re-issue.
      $dup = $conn->prepare(
          "SELECT id FROM commands
           WHERE device_id=? AND command=? AND status IN ('pending','sent')
           LIMIT 1 FOR UPDATE"
      );
      $dup->bind_param('is', $id, $cmd);
      $dup->execute();
      $dup->store_result();
      if ($dup->num_rows > 0) {
          $dup->close();
          $conn->commit();
          json_out(['ok' => false, 'error' => "A $cmd command is already pending for this device"]);
      }
      $dup->close();

      $stmt = $conn->prepare("INSERT INTO commands (device_id, command) VALUES (?,?)");
      $stmt->bind_param('is', $id, $cmd);
      $stmt->execute();
      $stmt->close();

      $conn->commit();
      json_out(['ok' => true, 'command_id' => $conn->insert_id]);
  } catch (Exception $e) {
      $conn->rollback();
      json_out(['ok' => false, 'error' => 'db error']);
  }
  ```
- Test covering it: none. Verified by `php -l` + transaction-structure inspection + stale-`sent`
  SQL simulation (item 4).
- Verified today: `php -l` passes on the current file. `command.php`'s transactional pattern
  confirmed (begin_transaction → `SELECT … FOR UPDATE` after `ORDER BY … LIMIT` → UPDATE →
  commit/rollback). Schema confirmed: `commands.status` enum('pending','sent','done','failed');
  `commands.created_at` datetime DEFAULT current_timestamp() (no ON UPDATE);
  `commands.updated_at` datetime DEFAULT current_timestamp() **ON UPDATE
  current_timestamp()**; `KEY device_id` exists. The expiry `UPDATE` and `INSERT` reference only
  existing columns, so no migration is needed.

### Files NOT changed (verified in scope)
- `api/command.php` — 90s retry reused as-is (different timestamp basis; no conflict with
  expiry). `api/ack.php` — sets `done`/`failed`, unchanged. `dashboard.php` — keeps its inline
  related-ids copy (out of scope; not an issue endpoint). `assets/app.js` — `pollForLockStatus`
  unchanged (it already stops at ~120s; the 5-min expiry is for re-issue, not dashboard UX).
