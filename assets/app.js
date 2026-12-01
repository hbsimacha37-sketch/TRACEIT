// ── Live map per device ──────────────────────────────────────────────────────
const maps   = {};
const markers = {};

// Default centre: Lusaka, Zambia
const DEFAULT_LAT = -15.3875;
const DEFAULT_LNG =  28.3228;

DEVICES.forEach(d => {
  const el = document.getElementById('map-' + d.id);
  if (!el) return;

  const lat = d.lat || DEFAULT_LAT;
  const lng = d.lng || DEFAULT_LNG;

  const m = L.map(el).setView([lat, lng], 14);
  L.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png', {
    attribution: '© <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors'
  }).addTo(m);

  markers[d.id] = L.marker([lat, lng]).addTo(m);
  maps[d.id]   = m;
});

// ── Poll device status every 15 seconds ─────────────────────────────────────
async function refresh() {
  for (const d of DEVICES) {
    try {
      const res  = await fetch(`api/device_status.php?device_id=${d.id}`);
      const data = await res.json();
      if (!data.ok) continue;

      const card = document.querySelector(`.device-card[data-id="${d.id}"]`);
      if (!card) continue;

      card.querySelector('.battery').textContent   = data.battery + '%';
      card.querySelector('.accuracy').textContent  = Math.round(data.accuracy) + 'm';
      card.querySelector('.lastseen').textContent  = data.last_seen || 'never';

      const badge = card.querySelector('.badge');
      badge.className   = 'badge ' + (data.online ? 'online' : 'offline');
      badge.textContent = data.online ? 'Online' : 'Offline';

      if (markers[d.id] && data.lat && data.lng) {
  markers[d.id].setLatLng([data.lat, data.lng]);
  // Don't call setView() here - it hijacks the user's pan/zoom every 15s
}
    } catch (err) {
      // Silent fail — network hiccup, try again next cycle
    }
  }
}

setInterval(refresh, 15000);
refresh();

// ── Recovery commands ────────────────────────────────────────────────────────
document.querySelectorAll('.btn-action').forEach(btn => {
  btn.addEventListener('click', async () => {
    const card = btn.closest('.device-card');
    const id   = card.dataset.id;
    const cmd  = btn.dataset.cmd;

    const pin = prompt(`Enter TRACE PIN to send ${cmd}:`);
    if (!pin) return;

    if (cmd === 'WIPE') {
      const confirm = prompt('⚠️ This will erase the device. Type WIPE to confirm:');
      if (confirm !== 'WIPE') return;
    }

    try {
      const res  = await fetch('api/send_command.php', {
        method:  'POST',
        headers: { 'Content-Type': 'application/json' },
        body:    JSON.stringify({ device_id: id, command: cmd, pin }),
      });
      const data = await res.json();
      if (data.ok) {
        if (cmd === 'PHOTO') {
          alert('📸 PHOTO command sent. Keep the TRACE IT app open on the device — the camera requires the app to be visible.');
          pollForPhoto(id, data.command_id);
        } else if (cmd === 'LOCK' || cmd === 'WIPE') {
          const adminActive = card.dataset.admin === '1';
          if (!adminActive) {
            alert('⚠️ Warning: This device has not confirmed Device Admin rights. The ' + cmd + ' command may fail. Check the device app to enable Device Admin, then retry.');
          }
          pollForLockStatus(id, data.command_id, cmd);
        } else {
          alert(`✅ ${cmd} command sent. It will execute within 60 seconds.`);
        }
      } else {
        alert(`❌ Error: ${data.error}`);
      }
    } catch (err) {
      alert('❌ Network error. Please try again.');
    }
  });
});

// ── Poll for LOCK / WIPE result ──────────────────────────────────────────────
function pollForLockStatus(deviceId, commandId, cmd) {
  let attempts = 0;
  const max = 35; // poll for up to ~3.5 minutes

  const interval = setInterval(async () => {
    attempts++;
    if (attempts > max) {
      clearInterval(interval);
      alert(`⏳ ${cmd} command sent but no confirmation received within 3.5 minutes. The device may be offline.`);
      return;
    }

    try {
      const res  = await fetch(`api/command_status.php?command_id=${commandId}`);
      const data = await res.json();

      if (!data.ok) return; // keep polling

      const status = data.status;
      const result = data.result || '';

      if (status === 'done') {
        clearInterval(interval);
        alert(`✅ ${cmd} executed successfully on the device.`);
      } else if (status === 'failed') {
        clearInterval(interval);
        if (result.toLowerCase().includes('admin')) {
          alert(`❌ ${cmd} failed: ${result}. Grant Device Admin on the device and retry.`);
        } else {
          alert(`❌ ${cmd} failed: ${result}.`);
        }
      }
      // For 'pending' or 'sent', keep polling
    } catch (e) {
      // silent fail, keep polling
    }
  }, 6000); // check every 6 seconds
}

// ── Poll for photo result ────────────────────────────────────────────────────
function pollForPhoto(deviceId, commandId) {
  let attempts = 0;
  const max    = 35; // poll for up to ~3.5 minutes

  const panel = document.getElementById('photo-' + deviceId);
  const img   = document.getElementById('photo-img-' + deviceId);
  // Keep the panel hidden until a real photo URL arrives (or a failure is
  // surfaced). Showing it here with an empty src caused a broken-image
  // placeholder to appear for the entire polling window.

  const interval = setInterval(async () => {
    attempts++;
    if (attempts > max) {
      clearInterval(interval);
      alert('⏳ Photo command sent but no image received within 3.5 minutes. The device may be offline or the camera may be unavailable.');
      return;
    }

    try {
      const res  = await fetch(`api/photo_result.php?command_id=${commandId}`);
      const data = await res.json();

      if (data.ok && data.photo_url) {
        clearInterval(interval);
        if (img) {
          img.src = data.photo_url + '?t=' + Date.now(); // cache-bust
          img.style.display = 'block';
        }
        if (panel) panel.style.display = 'block';
        return;
      }

      // Not ok: distinguish a hard failure (stop + alert) from pending (keep polling).
      if (data.failed) {
        clearInterval(interval);
        alert(`❌ Photo failed: ${data.result || 'capture error'}`);
      } else if (data.error && !data.pending) {
        // Unauthorized / not found / file missing — won't resolve by retrying.
        clearInterval(interval);
        alert(`❌ Photo unavailable: ${data.error}`);
      }
      // pending → keep polling
    } catch (e) {
      // silent fail, keep polling
    }
  }, 6000); // check every 6 seconds
}
