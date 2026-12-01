# Network-Aware Review — TRACEIT

## Evidence Summary

### Sub-task 1 — Hardcoded localhost/IP removal
- `grep` over all `*.php` files: only `DB_HOST = 'localhost'` and the fallback `$_SERVER['HTTP_HOST'] ?? 'localhost'` remain. Both are intentional (DB host, fallback default). No other localhost strings found.
- `grep` over all `*.js` files: no localhost or 127.0.0.1 strings found.
- **PASS**

### Sub-task 2 — PHP dynamic base URL
`config.php` lines 14–22 construct APP_URL from `$_SERVER['HTTP_HOST']`, HTTPS detection, and `dirname($_SERVER['SCRIPT_NAME'])`.

**BUG — SCRIPT_NAME varies by calling script:**  
`dirname()` of SCRIPT_NAME produces the directory of the *executing* PHP file, not the project root. When config.php is loaded via `db.php` → included by `api/send_command.php`, SCRIPT_NAME = `/TRACEIT/api/send_command.php`, so `dirname()` = `/TRACEIT/api`, and `APP_URL` = `http://host/TRACEIT/api`.

`auth.php` (included by `api/send_command.php`) then redirects unauthenticated requests to `APP_URL . '/index.php'` = `http://host/TRACEIT/api/index.php`, which does not exist (404).

For `dashboard.php` (root-level, `SCRIPT_NAME` = `/TRACEIT/dashboard.php`), `basePath` = `/TRACEIT` and the redirect is correct.

For `api/photo_result.php`, the code explicitly corrects for this by stripping the `/api` suffix from APP_URL (`preg_replace('#/api$#', '', rtrim(APP_URL, '/'))`). This workaround is correct for `photo_result.php` specifically, but `auth.php` has no equivalent correction.

**Triggering path:** Any request to `api/send_command.php` without a valid session (e.g., expired session, direct curl call) hits `auth.php`'s redirect with a wrong destination URL.

**Fix:** In `config.php`, derive `$basePath` from a fixed reference to `__DIR__` relative to the web root rather than from `SCRIPT_NAME`. The simplest correct approach is to use `$_SERVER['SCRIPT_NAME']` only up to the known app subdirectory depth, or use a constant `define('APP_BASE', '/TRACEIT')` and build APP_URL as `$scheme . '://' . $host . '/TRACEIT'`. Alternatively, `auth.php` could compute its own redirect URL from `$_SERVER['HTTP_HOST']` directly.

### Sub-task 3 — JS fetch/AJAX calls
`assets/app.js`:  
- Polling: `fetch('api/ping.php?status=1&device_id=${d.id}')` — relative URL ✓  
- Command: `fetch('api/send_command.php', {...})` — relative URL ✓  
- Photo poll: `fetch('api/photo_result.php?command_id=${commandId}')` — relative URL ✓  
No hardcoded origins. **PASS**

The `photo_result.php` returns an absolute `photo_url`. It correctly derives the project root URL by stripping `/api` from APP_URL (see lines 35–36). This works because `photo_result.php` is always in the `api/` directory. **PASS**

### Sub-task 4 — CORS headers
`includes/functions.php` `cors_headers()`: emits `Access-Control-Allow-Origin: *` dynamically — no hardcoded origin. **PASS**

### Sub-task 5 — sw.js cache URLs
All entries in `SHELL` array use root-relative paths (`/TRACEIT/...`). Fetch handler skips `url.origin !== self.location.origin` and `/TRACEIT/api/` paths. No absolute localhost URLs. **PASS**

### Sub-task 6 — manifest.json
`"start_url": "/TRACEIT/"`, `"scope": "/TRACEIT/"` — root-relative. **PASS**

### Sub-task 7 — DB config localhost
`DB_HOST = 'localhost'` — intentional, correct. **PASS**

### Sub-task 8 — NETWORK_ACCESS.md
File exists at `TRACEIT/NETWORK_ACCESS.md`. Contains LAN access instructions, ngrok tunneling instructions, Flutter `baseUrl` guidance, and explanation of dynamic URL construction. **PASS**

### Flutter config.dart
`flutter_app/lib/config.dart` contains a hardcoded ngrok URL (`cozily-wired-isolated.ngrok-free.dev`). NETWORK_ACCESS.md documents this as an expected compile-time constant that must be updated before each build. This is an acknowledged trade-off, not a regression.

---

## Blocker

**B1 — auth.php redirect produces 404 when called from api/ subdirectory**

- File: `config.php` lines 17–22; `includes/auth.php` line 5
- Root cause: `basePath` is derived from `dirname($_SERVER['SCRIPT_NAME'])`, which equals `/TRACEIT/api` when any file under `api/` boots config.php. APP_URL therefore becomes `http://host/TRACEIT/api` instead of `http://host/TRACEIT`.
- Consequence: Unauthenticated requests to `api/send_command.php` are redirected to `http://host/TRACEIT/api/index.php` (404) instead of `http://host/TRACEIT/index.php` (the login page). Session-expired users see a silent JS error rather than a login redirect.
- Correction: Replace the SCRIPT_NAME-based path derivation with a fixed subdirectory constant. For example in `config.php`:
  ```php
  // Replace lines 17-22 with:
  $basePath = '/TRACEIT'; // hardcode the app's document-root-relative path
  define('APP_URL', $scheme . '://' . $host . $basePath);
  ```
  This is not a "hardcoded IP/host" — it is the app's subpath, which is fixed for this XAMPP deployment and does not change across networks. `photo_result.php`'s `/api`-stripping workaround can then also be removed.
