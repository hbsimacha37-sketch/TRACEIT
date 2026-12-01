<?php
require_once __DIR__ . '/db.php';
require_once __DIR__ . '/includes/functions.php';
require_once __DIR__ . '/includes/auth.php';

$uid = (int)$_SESSION['user_id'];

// Find all user IDs that share the same normalized phone number
// This handles format mismatches: 0976495351, +260976495351, 260976495351
$userPhone = $conn->query("SELECT phone FROM users WHERE id=$uid")->fetch_assoc()['phone'] ?? '';
$digits = preg_replace('/\D+/', '', $userPhone);
// Normalize to 9-digit suffix for comparison
$suffix = strlen($digits) >= 9 ? substr($digits, -9) : $digits;
$likePattern = $conn->real_escape_string('%' . $suffix);
$relatedIds = [$uid];
if ($suffix) {
    $res = $conn->query("SELECT id FROM users WHERE phone LIKE '$likePattern'");
    while ($row = $res->fetch_assoc()) {
        $relatedIds[] = (int)$row['id'];
    }
}
$relatedIds = array_unique($relatedIds);
$idList = implode(',', $relatedIds);

$result = $conn->query("SELECT * FROM devices WHERE user_id IN ($idList) ORDER BY id DESC");
$devices = [];
while ($row = $result->fetch_assoc()) {
    $devices[] = $row;
}
?>
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>TRACE IT — Dashboard</title>

  <!-- PWA manifest & theme -->
  <link rel="manifest" href="manifest.json">
  <meta name="theme-color" content="#0052FF">

  <!-- Mobile web-app capable -->
  <meta name="mobile-web-app-capable" content="yes">
  <meta name="apple-mobile-web-app-capable" content="yes">
  <meta name="apple-mobile-web-app-status-bar-style" content="default">
  <meta name="apple-mobile-web-app-title" content="TRACE IT">
  <link rel="apple-touch-icon" href="assets/icons/icon-192.png">

  <link rel="stylesheet" href="assets/style.css">
  <link rel="stylesheet" href="https://unpkg.com/leaflet@1.9.4/dist/leaflet.css"/>
  <script src="https://unpkg.com/leaflet@1.9.4/dist/leaflet.js"></script>
</head>
<body>
<header class="topbar">
  <div class="logo">📍 <span>TRACE IT</span></div>
  <a href="logout.php" class="logout">Logout</a>
</header>

<main class="container">
  <?php if (empty($devices)): ?>
    <div class="card">
      <h3>No devices yet</h3>
      <p>Install the TRACE IT app on your phone and register with your number: <b><?= clean($_SESSION['phone']) ?></b></p>
    </div>
  <?php else: foreach ($devices as $d): ?>
    <div class="card device-card" data-id="<?= (int)$d['id'] ?>" data-admin="<?= (int)$d['admin_active'] ?>">
      <div class="device-head">
        <h3><?= clean($d['device_name'] ?: 'My Phone') ?></h3>
        <span class="badge <?= $d['online'] ? 'online' : 'offline' ?>">
          <?= $d['online'] ? 'Online' : 'Offline' ?>
        </span>
      </div>

      <div id="map-<?= (int)$d['id'] ?>" class="map"></div>

      <div class="status-row">
        <div class="chip">🔋 <b class="battery"><?= (int)$d['battery'] ?>%</b></div>
        <div class="chip">🎯 <b class="accuracy"><?= (int)$d['accuracy'] ?>m</b></div>
        <div class="chip">🕒 <b class="lastseen"><?= clean($d['last_seen'] ?: 'never') ?></b></div>
      </div>

      <div class="actions">
        <button class="btn-action" data-cmd="LOCK">🔒 LOCK</button>
        <button class="btn-action" data-cmd="RING">🔔 RING</button>
        <button class="btn-action" data-cmd="PHOTO">📸 PHOTO</button>
        <button class="btn-action danger" data-cmd="WIPE">⚠️ WIPE</button>
      </div>

      <!-- Photo result panel (hidden until a photo arrives) -->
      <div class="photo-panel" id="photo-<?= (int)$d['id'] ?>" style="display:none">
        <p style="font-size:12px;color:#666;margin:8px 0 4px">📸 Last captured photo:</p>
        <img id="photo-img-<?= (int)$d['id'] ?>" src="" alt="Captured photo"
             style="width:100%;border-radius:8px;border:1px solid #ddd"/>
      </div>
    </div>
  <?php endforeach; endif; ?>
</main>

<script>
const DEVICES = <?= json_encode(array_map(fn($d) => [
    'id'           => (int)$d['id'],
    'lat'          => (float)$d['lat'],
    'lng'          => (float)$d['lng'],
    'battery'      => (int)$d['battery'],
    'accuracy'     => (float)$d['accuracy'],
    'last_seen'    => $d['last_seen'],
    'online'       => (bool)$d['online'],
    'admin_active' => (bool)$d['admin_active'],
], $devices)) ?>;
</script>
<script src="assets/app.js"></script>
<!-- Service Worker registration -->
<script>
  if ('serviceWorker' in navigator) {
    window.addEventListener('load', function () {
      navigator.serviceWorker.register('sw.js')
        .catch(function (err) { console.warn('SW registration failed:', err); });
    });
  }
</script>
</body>
</html>
