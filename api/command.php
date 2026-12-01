<?php
require_once __DIR__ . '/../db.php';
require_once __DIR__ . '/../includes/functions.php';

cors_headers();

$uid = clean($_GET['device_uid'] ?? '');
if (!$uid) {
    json_out(['ok' => false, 'error' => 'Missing device_uid'], 400);
}

$d = $conn->query(
    "SELECT id FROM devices WHERE device_uid='" . $conn->real_escape_string($uid) . "'"
)->fetch_assoc();

if (!$d) {
    json_out(['ok' => false, 'error' => 'Unknown device'], 404);
}

$did = (int)$d['id'];

// Expire commands never acknowledged within 5 minutes (by created_at, which is
// stable across the 90s retry that bumps updated_at). This stops the retry from
// re-delivering a stuck command forever and avoids re-executing a stale command
// if the device comes back online after the user already re-issued.
$conn->query(
    "UPDATE commands SET status='failed', result='expired: no acknowledgement within 5 minutes'
     WHERE device_id=$did AND status IN ('pending','sent')
     AND created_at < NOW() - INTERVAL 5 MINUTE"
);

$conn->begin_transaction();
try {
    $stmt = $conn->prepare(
        "SELECT id, command, payload FROM commands
         WHERE device_id=? AND (status='pending' OR (status='sent' AND updated_at < NOW() - INTERVAL 90 SECOND))
         ORDER BY id ASC LIMIT 1 FOR UPDATE"
    );
    $stmt->bind_param('i', $did);
    $stmt->execute();
    $row = $stmt->get_result()->fetch_assoc();
    $stmt->close();

    if ($row) {
        $upd = $conn->prepare("UPDATE commands SET status='sent' WHERE id=?");
        $cid = (int)$row['id'];
        $upd->bind_param('i', $cid);
        $upd->execute();
        $upd->close();
        $conn->commit();
        json_out([
            'ok'         => true,
            'command'    => $row['command'],
            'command_id' => $cid,
            'payload'    => $row['payload'],
        ]);
    }

    $conn->commit();
    json_out(['ok' => true, 'command' => null]);
} catch (Exception $e) {
    $conn->rollback();
    json_out(['ok' => false, 'error' => 'db error']);
}
