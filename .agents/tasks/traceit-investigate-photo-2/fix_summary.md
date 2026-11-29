# Fix Summary — TRACEIT Take Photo Timeout
**Date:** 2026-11-29  
**Branch:** main  
**Commit:** (see git log)

---

## Root Cause

The dashboard's `pollForPhoto()` polled for a maximum of 120 seconds (20 attempts × 6 s each). Database evidence shows command 189 took 156 seconds end-to-end (device pickup latency + Camera2 open/capture + base64 encode + ngrok HTTP POST). The photo arrived on disk successfully at 22:12:00, but the dashboard had already stopped polling at 22:11:24. No code logic was broken; the window was simply shorter than worst-case device latency.

---

## Changes Made

### File: `assets/app.js`

**Change 1 — Polling count**

| | Before | After |
|---|---|---|
| Line | `const max    = 20; // poll for up to ~2 minutes` | `const max    = 30; // poll for up to ~3 minutes` |
| Effect | 120-second window (20 × 6 s) | 180-second window (30 × 6 s) — covers observed 156 s worst case with 24 s margin |

**Change 2 — Timeout alert message**

| | Before | After |
|---|---|---|
| Text | `'⏳ Photo command sent but no image received within 2 minutes...'` | `'⏳ Photo command sent but no image received within 3 minutes...'` |
| Effect | Message now accurately reflects the actual 3-minute window |

---

## APK Rebuild Required?

**No.** Both changes are in `assets/app.js`, a static file served by Apache. The browser picks up the new version on the next page load. No Flutter code was touched, no APK rebuild or reinstall is needed.

---

## Files Changed

| File | Type | Rebuild needed |
|------|------|----------------|
| `assets/app.js` | JS (server-side static asset) | No |

---

## What Was Not Changed

All other files (`send_command.php`, `ack.php`, `photo_result.php`, `command_handler.dart`, `main.dart`, `MainActivity.kt`) are correct per the investigation report and were not modified.
