<?php
require_once __DIR__ . '/../db.php';
require_once __DIR__ . '/../includes/functions.php';

cors_headers();

$in         = json_decode(file_get_contents('php://input'), true) ?? [];
$cid        = (int)($in['command_id'] ?? 0);
$device_uid = clean($in['device_uid'] ?? '');
$result     = clean($in['result'] ?? 'done');
$ok         = !empty($in['ok']);

if (!$cid || !$device_uid) {
    json_out(['ok' => false, 'error' => 'Missing command_id or device_uid'], 400);
}

// Only accept an ack for a command that was actually delivered (status='sent')
// to the device that is acking it. This stops an outsider from marking
// arbitrary commands done/failed or injecting a photo by guessing command ids.
$stmt = $conn->prepare(
    "SELECT c.id FROM commands c
     JOIN devices d ON c.device_id = d.id
     WHERE c.id = ? AND d.device_uid = ? AND c.status = 'sent'"
);
$stmt->bind_param('is', $cid, $device_uid);
$stmt->execute();
$stmt->store_result();
$allowed = $stmt->num_rows > 0;
$stmt->close();

if (!$allowed) {
    json_out(['ok' => false, 'error' => 'Command not found or not ackable'], 404);
}

$status = $ok ? 'done' : 'failed';
$stmt = $conn->prepare("UPDATE commands SET status=?, result=? WHERE id=?");
$stmt->bind_param('ssi', $status, $result, $cid);
$stmt->execute();
$stmt->close();

// If PHOTO command succeeded — save the base64 image
if ($ok && !empty($in['image'])) {
    $dir = __DIR__ . '/../uploads';
    if (!is_dir($dir)) {
        mkdir($dir, 0755, true);
    }
    $imageData = preg_replace('#^data:image/\w+;base64,#i', '', $in['image']);
    file_put_contents("$dir/photo_$cid.jpg", base64_decode($imageData));
}

json_out(['ok' => true]);
