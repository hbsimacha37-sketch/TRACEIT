<?php
require_once __DIR__ . '/../db.php';
require_once __DIR__ . '/../includes/functions.php';

cors_headers();

$in          = json_decode(file_get_contents('php://input'), true) ?? [];
$phone = normalize_phone($in['phone'] ?? '');
$device_uid  = clean($in['device_uid'] ?? '');
$device_name = clean($in['device_name'] ?? 'Phone');
$pin         = $in['pin'] ?? '';
$trusted     = $in['trusted'] ?? [];
$sim_iccid = clean($in['sim_iccid'] ?? '');
$admin_active = (int)(!empty($in['admin_active']));

if (!$phone || !$device_uid || !$pin) {
    json_out(['ok' => false, 'error' => 'Missing required fields'], 400);
}

// Find or create user
$u = $conn->query("SELECT id FROM users WHERE phone='" . $conn->real_escape_string($phone) . "'")->fetch_assoc();
if (!$u) {
    $conn->query("INSERT INTO users (phone) VALUES ('" . $conn->real_escape_string($phone) . "')");
    $uid = $conn->insert_id;
} else {
    $uid = (int)$u['id'];
}

$hash = password_hash($pin, PASSWORD_DEFAULT);

$stmt = $conn->prepare(
    "INSERT INTO devices (user_id, device_uid, device_name, trace_pin, sim_iccid, admin_active, online, last_seen)
     VALUES (?,?,?,?,?,?,1,NOW())
     ON DUPLICATE KEY UPDATE device_name=VALUES(device_name), trace_pin=VALUES(trace_pin), sim_iccid=VALUES(sim_iccid), admin_active=VALUES(admin_active), online=1, last_seen=NOW()"
);
$stmt->bind_param('issssi', $uid, $device_uid, $device_name, $hash, $sim_iccid, $admin_active);
$stmt->execute();

$dev = $conn->query("SELECT id FROM devices WHERE device_uid='" . $conn->real_escape_string($device_uid) . "'")->fetch_assoc();
$did = (int)$dev['id'];

// Replace trusted numbers
$conn->query("DELETE FROM trusted_numbers WHERE device_id=$did");
foreach ((array)$trusted as $t) {
    $t = clean($t);
    if ($t) {
        $conn->query("INSERT INTO trusted_numbers (device_id, phone) VALUES ($did,'" . $conn->real_escape_string($t) . "')");
    }
}

json_out(['ok' => true, 'device_id' => $did]);
