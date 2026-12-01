# Extend photo polling window from 120 s to 180 s

The dashboard's `pollForPhoto()` was timing out before the device acked, causing the ⏳ message even though the photo had been captured and written to disk successfully. The investigation measured command 189 completing in 156 seconds, 36 seconds past the previous 120-second window. This commit raises `max` from 20 to 30 (30 × 6 s = 180 s) and updates the timeout alert text to match. No Flutter code was touched.

**Watch for:** The 180-second window is derived from one measured worst case (156 s). If network conditions worsen — longer ngrok latency, slower device pickup — the window could be exceeded again. *(likely: based on measured worst-case with no additional headroom beyond 24 s)*

**Verdict**: APPROVED

---

## High-level view

The root cause was a timing mismatch, not a logic bug: the photo pipeline was working correctly end-to-end, but the browser stopped waiting 36 seconds before the device finished. Raising the poll count from 20 to 30 directly closes that gap. The change is confined to two lines of `assets/app.js` and takes effect on the next browser page load — no APK rebuild, no server restart, no database migration.

The fix is correctly scoped to the confirmed root cause. LOCK, RING, WIPE, and GPS use `pollForLockStatus()`, a separate function untouched by this diff. No field names, URL structures, or status strings were altered, so no cross-component mismatches were introduced.

The 180-second ceiling is adequate for the observed worst case but carries thin margin. If the Vivo y66i is on a congested network or takes longer to wake the camera, a future command could exceed 180 s. The 24-second buffer is real but not generous.

---

<details>
<summary>Issues (1)</summary>

1. **Thin polling margin** — The new 180-second window covers the observed 156-second worst case with only 24 seconds of headroom. If ngrok latency spikes or the device poll cycle is delayed, a future command could exceed the window again. Consider raising `max` to 35–40 (210–240 s) or making the value configurable, since the cost of a wider window is negligible (the interval clears immediately on success). *(likely)*

</details>

---

<details>
<summary>Details</summary>

### Polling window vs. observed and theoretical worst-case latency

The slowest measured end-to-end time was 156 seconds (command 189): up to 60 s device poll cycle + Camera2 open/capture + base64 encode + ngrok HTTP POST. The previous `max = 20` (120 s) window ended at 22:11:24; the ack arrived at 22:12:00. The diff's `max = 30` (180 s) means polling would still be running at attempt 26 when that ack lands.

The concern is that the theoretical worst-case breakdown adds up to ~172 seconds, leaving only 8 seconds of margin at the ceiling and 24 seconds against the measured worst case. A single ngrok round-trip slowdown under load could push a future command past 180 s. Raising to `max = 35` (210 s) would cost nothing on fast completions — the interval clears immediately on success — and would provide meaningful headroom against variable network conditions.

</details>

---

<details>
<summary>File map</summary>

| File | What changed |
|------|-------------|
| `assets/app.js` | `max` raised from 20 to 30; timeout alert updated from "2 minutes" to "3 minutes" |
| `.agents/tasks/traceit-investigate-photo-2/fix_summary.md` | New file — coder's record of the fix (not production code) |

Full diff: `git -C c:\xampp\htdocs\TRACEIT diff HEAD~1...HEAD`

</details>
