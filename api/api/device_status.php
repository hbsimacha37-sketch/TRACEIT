<?php
require_once __DIR__ . '/../db.php';
require_once __DIR__ . '/../includes/functions.php';
require_once __DIR__ . '/../includes/auth.php';

$uid = (int)$_SESSION['user_id'];
$device_id = (int)($_GET['device_id'] ?? 0);

if (!$device_id) {
    json_out(['ok' => false, 'error' => 'Missing device_id'], 400);
}

// Only allow devices owned by this user (or their sub-users)
$relatedIds = owned_user_ids($conn, $uid);
$idList = implode(',', array_map('intval', $relatedIds));

$row = $conn->query(
    "SELECT lat, lng, battery, accuracy, last_seen, online, admin_active 
     FROM devices 
     WHERE id = $device_id AND user_id IN ($idList)"
)->fetch_assoc();

if (!$row) {
    json_out(['ok' => false, 'error' => 'Device not found'], 404);
}

json_out([
    'ok' => true,
    'lat' => (float)$row['lat'],
    'lng' => (float)$row['lng'],
    'battery' => (int)$row['battery'],
    'accuracy' => (float)$row['accuracy'],
    'last_seen' => $row['last_seen'],
    'online' => (bool)$row['online'],
    'admin_active' => (bool)$row['admin_active'],
]);
