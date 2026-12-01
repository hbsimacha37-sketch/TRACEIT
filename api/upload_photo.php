<?php
require_once __DIR__ . '/../db.php';
require_once __DIR__ . '/../includes/functions.php';

cors_headers();

$uid = clean($_POST['device_uid'] ?? '');
$cid = (int)($_POST['command_id'] ?? 0);

if (!$uid || !$cid) {
    json_out(['ok' => false, 'error' => 'Missing device_uid or command_id'], 400);
}

if (empty($_FILES['photo']['tmp_name'])) {
    json_out(['ok' => false, 'error' => 'No photo uploaded'], 400);
}

// Verify this command belongs to this device and is a PHOTO command
$d = $conn->query("SELECT id FROM devices WHERE device_uid='" . $conn->real_escape_string($uid) . "'")->fetch_assoc();
if (!$d) {
    json_out(['ok' => false, 'error' => 'Unknown device'], 404);
}
$did = (int)$d['id'];

$c = $conn->query("SELECT id FROM commands WHERE id=$cid AND device_id=$did AND command='PHOTO'")->fetch_assoc();
if (!$c) {
    json_out(['ok' => false, 'error' => 'Invalid command'], 404);
}

$dest = __DIR__ . '/../uploads/photo_' . $cid . '.jpg';
if (!is_dir(__DIR__ . '/../uploads')) {
    mkdir(__DIR__ . '/../uploads', 0755, true);
}

if (!move_uploaded_file($_FILES['photo']['tmp_name'], $dest)) {
    json_out(['ok' => false, 'error' => 'Failed to save photo'], 500);
}

$conn->query("UPDATE commands SET status='done', result='photo uploaded' WHERE id=$cid");

json_out(['ok' => true]);
