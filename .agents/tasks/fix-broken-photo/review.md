# Review: Fix Broken / Failing-to-Load Photo

## Change Under Review

**File changed:** `api/photo_result.php` (modified 11/17/2026)

**Before (per prior investigation report §7):**
```php
json_out(['ok' => true, 'photo_url' => 'uploads/photo_' . $cid . '.jpg']);
```

**After (current file, lines 30–38):**
```php
// Build an absolute URL so the browser can resolve it regardless of
// which page hosts the img element.  APP_URL is set in config.php (via
// db.php) using SCRIPT_NAME, which here points to /TRACEIT/api/…, so we
// strip the trailing /api segment to get the project root URL.
$projectUrl = rtrim(preg_replace('#/api$#', '', rtrim(APP_URL, '/')), '/');

json_out([
    'ok'        => true,
    'photo_url' => $projectUrl . '/uploads/photo_' . $cid . '.jpg',
]);
```

No other files were modified.

---

## URL Construction Analysis

`config.php` builds `APP_URL` dynamically from `SCRIPT_NAME` and `HTTP_HOST`. When `photo_result.php` executes:

- `SCRIPT_NAME` = `/TRACEIT/api/photo_result.php`
- `dirname(...)` = `/TRACEIT/api`
- `APP_URL` = `http://localhost/TRACEIT/api`

The fix then strips `/api` from the end:

```
rtrim("http://localhost/TRACEIT/api", '/')  → "http://localhost/TRACEIT/api"
preg_replace('#/api$#', '', ...)             → "http://localhost/TRACEIT"
rtrim(..., '/')                              → "http://localhost/TRACEIT"
```

Final `photo_url`: `http://localhost/TRACEIT/uploads/photo_N.jpg`

**Save path in `ack.php` (line 20):** `__DIR__ . '/../uploads/photo_$cid.jpg'` = `c:\xampp\htdocs\TRACEIT\uploads\photo_N.jpg`

Under XAMPP that path maps to `http://localhost/TRACEIT/uploads/photo_N.jpg`. The URL and the save path are consistent. ✓

**Consumer in `app.js` (line 120):** `img.src = data.photo_url + '?t=' + Date.now()`

Receives an absolute URL and sets it directly — no path-relative resolution issue. ✓

The fetch of `photo_result.php` itself (line 114) is relative (`api/photo_result.php`), called from `dashboard.php` at `/TRACEIT/dashboard.php`, which correctly resolves to `/TRACEIT/api/photo_result.php`. ✓

---

## Root Cause Assessment

The prior investigation identified two issues:
1. The APK was never run on Android (MissingPluginException) — **resolved by APK deployment** (upload files `photo_106.jpg`, `photo_107.jpg`, `photo_108.jpg` exist as of 11/17, confirming the Android pipeline is working).
2. `photo_result.php` returned a relative URL — **fixed by this change**.

The relative URL previously (`uploads/photo_N.jpg`) resolved correctly under XAMPP when the browser loaded the dashboard from `/TRACEIT/dashboard.php`. It would have failed if the dashboard were accessed from a different path depth or if the fetch were initiated from a subpage. The absolute URL is unambiguously correct and removes that fragility.

---

## Missed Display Locations

`photo_result.php` is the only server endpoint returning a photo URL. The only consumer is `app.js` → `pollForPhoto()`. The `dashboard.php` `<img id="photo-img-...">` element is populated exclusively through that path. No other PHP templates or views render `photo_url`. Nothing was missed. ✓

---

## Other Functionality

- `ack.php`, `send_command.php`, `command.php`, `ping.php` are all unchanged and unaffected.
- The change adds no new query parameters, no new database access, and no new side effects.
- The only new dependency is `APP_URL`, which `photo_result.php` already has access to through `db.php` → `config.php`. ✓

---

## Pre-existing UX Issue (Out of Scope)

`app.js` lines 102–104 show the photo panel immediately with `img.src = ''` on command send, before any poll succeeds. This renders a broken-image placeholder during the polling wait. This was identified in the prior investigation report (§9 / Recommendation Fix 2) and was present before this change. It is not introduced by this fix and is out of scope for this review.

---

## Verdict

**APPROVED.** The URL construction is correct and consistent with the save path. No callers or display locations were missed. No existing functionality is broken by the change.
