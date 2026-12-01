# Mobile / PWA Review — TRACEIT

Reviewed files: `assets/style.css`, `index.php`, `dashboard.php`, `manifest.json`, `sw.js`.  
No git history is present; review is against current content.

---

## 1. Responsiveness

### 1a. `.login-card` fixed width
**PASS.** The old `width: 360px` has been replaced with `width: min(360px, 94vw)` (style.css line ~43). On a 320 px viewport this resolves to ~300 px, eliminating the overflow.

### 1b. `.container` width
**PASS.** `.container` carries both `max-width: 960px` and `width: 100%` (style.css line ~108–110). On narrow screens it fills the viewport.

### 1c. Touch targets ≥ 44 px
**PASS.**
- `.btn-primary`: `padding: 14px; min-height: 44px` (line ~71–73).
- `.btn-action`: `padding: 14px 8px; min-height: 44px` (line ~153–155).
- `.logout`: `min-height: 44px` with flex centering (line ~100–103).

### 1d. Media query for ≤ 480 px phones
**PASS.** `@media (max-width: 480px)` block is present and adjusts `.login-card`, `.card`, `.btn-action`, `.chip`, and `.device-head h3` (style.css lines ~188–208).

A `@media (max-width: 600px)` block also collapses `.actions` from a 4-column to a 2-column grid, which is the critical layout fix for small phones.

### 1e. Map height responsive
**PASS.** `.map` uses `height: clamp(200px, 40vw, 300px)` (style.css line ~133). On a 320 px screen this gives 128 px, clamped to 200 px minimum. On a 750 px screen it gives 300 px, clamped at the maximum. Scales continuously between those bounds.

---

## 2. PWA

### 2a. `manifest.json` exists with required fields
**PASS.** File is present. Required fields verified:
- `name`: "TRACE IT"
- `short_name`: "TraceIt"
- `start_url`: "/TRACEIT/"
- `display`: "standalone"
- `icons`: two entries (192×192, 512×512) with `src`, `sizes`, `type`

Icon files `assets/icons/icon-192.png` and `assets/icons/icon-512.png` exist on disk (confirmed via directory listing). `purpose: "any maskable"` combines both purposes on a single entry; this is valid per the W3C spec but some older Android Chrome versions prior to ~2021 treat the combined value as unknown purpose and fall back to the first icon — acceptable for the target.

### 2b. `sw.js` exists with valid cache strategy
**PASS.** File is present. Implements:
- **Install**: pre-caches app shell with `caches.addAll()`.
- **Activate**: deletes stale caches; calls `self.clients.claim()`.
- **Fetch**: network-first with cache fallback for same-origin GET requests. API calls under `/TRACEIT/api/` are excluded from interception, which is correct — command and photo endpoints must reach the network.
- `self.skipWaiting()` is called in install to activate the new SW immediately.

### 2c. Manifest link and SW registration in both pages
**PASS.**
- `index.php`: `<link rel="manifest" href="manifest.json">` in `<head>`; SW registration `<script>` block after `</body>` open tag but before `</html>` — technically outside `<body>`, which is non-standard HTML. Browsers tolerate this, but the script executes normally because it is encountered during parse. Not a functional blocker.
- `dashboard.php`: `<link rel="manifest" href="manifest.json">` in `<head>`; SW registration `<script>` inside `</body>` (before `</html>`), which is the standard placement.

---

## 3. Cross-browser

### 3a. Vendor prefixes
**PASS.**
- `position: -webkit-sticky` precedes `position: sticky` in `.topbar` (style.css lines ~95–97), covering Safari < 13.
- `-webkit-tap-highlight-color: transparent` on `.btn-primary` and `.btn-action` suppresses the grey tap flash on Android WebView / Chrome for Android.
- No other properties in the file require vendor prefixes for the stated target (modern browsers).

### 3b. CSS gradient syntax
**PASS.** `.login-body` uses `background: linear-gradient(135deg, #0052FF 0%, #000 100%)` — standard W3C syntax, supported unprefixed in all browsers since 2013. The old `-webkit-linear-gradient` prefix is not needed for modern browsers and its absence is correct.

---

## 4. Regression check

### 4a. OTP flow (index.php)
**PASS.** PHP logic unchanged: `send_otp` step validates phone, inserts OTP, calls `send_sms`, sets `$_SESSION['pending_phone']`, advances to `verify` step. `verify` step checks OTP, sets session, redirects to `dashboard.php`. No structural change to form names, hidden fields, or redirect target.

### 4b. Leaflet map (dashboard.php / app.js)
**PASS.** Map div IDs `map-{id}` match `app.js` selectors. Leaflet CSS/JS CDN links are present and unchanged. Map container element and `DEVICES` JSON initialization are intact.

### 4c. Command buttons (app.js)
**PASS.** `.btn-action[data-cmd]` attributes are intact in dashboard.php. `app.js` `querySelectorAll('.btn-action')` listener is unchanged. POST to `api/send_command.php` with `device_id`, `command`, `pin` is intact.

### 4d. Photo polling (app.js)
**PASS.** `pollForPhoto(deviceId, commandId)` is intact. Photo panel IDs `photo-{id}` and `photo-img-{id}` match dashboard.php. Cache-bust `?t=Date.now()` appended to `img.src` is intact (this was the fix from the previous broken-photo task).

---

## 5. Minor observations (non-blocking)

- **`index.php` SW script placement**: The SW registration `<script>` appears after `</body>` but before `</html>`. Browsers handle this, but it is invalid HTML. Moving it inside `<body>` before `</body>` would conform to spec. This does not block PWA install or any user-visible feature.
- **SW caches `dashboard.php` and `index.php`**: These are PHP files. The SW will cache the HTTP response, which may be a redirect or authenticated page. On cache miss or network failure, the cached response could be served stale. For this app's threat model (personal tracker, not a public app) this is an acceptable trade-off. The `/TRACEIT/api/` exclusion correctly prevents command/photo API calls from being served from cache.
- **`purpose: "any maskable"` on both icons**: Per spec, `"any maskable"` is valid. If strict Chrome on Android compliance is needed, separate entries with `"purpose": "any"` and `"purpose": "maskable"` are preferred, but the combined form installs without error on current Chrome/Edge/Firefox.
