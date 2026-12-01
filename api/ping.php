<?php
require_once __DIR__ . '/../db.php';
require_once __DIR__ . '/../includes/functions.php';

cors_headers();

// ---------- Web dashboard polling ----------
if (($_GET['status'] ?? '') === '1' && isset($_GET['device_id'])) {
    $id = (int)$_GET['device_id'];
    $d  = $conn->query("SELECT lat,lng,battery,accuracy,online,last_seen FROM devices WHERE id=$id")->fetch_assoc();
    if (!$d) {
        json_out(['ok' => false, 'error' => 'Device not found'], 404);
    }
    // Mark online if last seen within 3 minutes
    $online = $d['last_seen'] && (time() - strtotime($d['last_seen']) < 180);
    json_out([
        'ok'        => true,
        'lat'       => (float)$d['lat'],
        'lng'       => (float)$d['lng'],
        'battery'   => (int)$d['battery'],
        'accuracy'  => (float)$d['accuracy'],
        'online'    => $online,
        'last_seen' => $d['last_seen'],
    ]);
}

// ---------- Device pushing location ----------
$in  = json_decode(file_get_contents('php://input'), true) ?? [];
$uid = clean($in['device_uid'] ?? '');
$lat = (float)($in['lat'] ?? 0);
$lng = (float)($in['lng'] ?? 0);
$acc = (float)($in['accuracy'] ?? 0);
$bat = (int)($in['battery'] ?? 0);
$admin_active = isset($in['admin_active']) ? (int)(bool)$in['admin_active'] : null;

if (!$uid) {
    json_out(['ok' => false, 'error' => 'Missing device_uid'], 400);
}

if ($admin_active !== null) {
    $stmt = $conn->prepare(
        "UPDATE devices SET lat=?, lng=?, accuracy=?, battery=?, admin_active=?, online=1, last_seen=NOW() WHERE device_uid=?"
    );
    $stmt->bind_param('dddids', $lat, $lng, $acc, $bat, $admin_active, $uid);
} else {
    $stmt = $conn->prepare(
        "UPDATE devices SET lat=?, lng=?, accuracy=?, battery=?, online=1, last_seen=NOW() WHERE device_uid=?"
    );
    $stmt->bind_param('dddds', $lat, $lng, $acc, $bat, $uid);
}
$stmt->execute();

// Log to location history
$d = $conn->query("SELECT id FROM devices WHERE device_uid='" . $conn->real_escape_string($uid) . "'")->fetch_assoc();
if ($d) {
    $did = (int)$d['id'];
    $conn->query("INSERT INTO locations (device_id, lat, lng, accuracy, battery) VALUES ($did,$lat,$lng,$acc,$bat)");
}

json_out(['ok' => true]);
