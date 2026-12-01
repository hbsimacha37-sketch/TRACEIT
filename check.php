<?php
require_once __DIR__ . '/db.php';
header('Content-Type: text/plain');

echo "=== USERS ===\n";
$r = $conn->query("SELECT id, phone, created_at FROM users ORDER BY id");
while ($row = $r->fetch_assoc()) {
    echo "ID {$row['id']} | Phone: {$row['phone']} | {$row['created_at']}\n";
}

echo "\n=== DEVICES ===\n";
$r = $conn->query("SELECT id, user_id, device_uid, device_name, online, last_seen FROM devices ORDER BY id");
while ($row = $r->fetch_assoc()) {
    echo "ID {$row['id']} | User {$row['user_id']} | UID " . substr($row['device_uid'],0,8) . "... | {$row['device_name']} | Online: {$row['online']} | {$row['last_seen']}\n";
}

echo "\n=== TRUSTED NUMBERS ===\n";
$r = $conn->query("SELECT device_id, phone FROM trusted_numbers");
while ($row = $r->fetch_assoc()) {
    echo "Device {$row['device_id']} → {$row['phone']}\n";
}

echo "\n=== LATEST LOCATIONS ===\n";
$r = $conn->query("SELECT device_id, lat, lng, battery, created_at FROM locations ORDER BY id DESC LIMIT 5");
while ($row = $r->fetch_assoc()) {
    echo "Device {$row['device_id']} | {$row['lat']},{$row['lng']} | {$row['battery']}% | {$row['created_at']}\n";
}