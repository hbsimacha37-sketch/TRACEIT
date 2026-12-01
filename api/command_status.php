<?php
if (session_status() === PHP_SESSION_NONE) session_start();
require_once __DIR__ . '/../db.php';
require_once __DIR__ . '/../includes/functions.php';

cors_headers();

// Dashboard endpoint — require the session and scope the lookup to devices
// the caller owns, so a sequential command_id can't enumerate other users'
// command outcomes.
if (empty($_SESSION['user_id'])) {
    json_out(['ok' => false, 'error' => 'Unauthorized'], 401);
}

$uid = (int)$_SESSION['user_id'];
$command_id = (int)($_GET['command_id'] ?? 0);
if (!$command_id) {
    json_out(['ok' => false, 'error' => 'Missing command_id'], 400);
}

$relatedIds = owned_user_ids($conn, $uid);
$idList = implode(',', $relatedIds);

$stmt = $conn->prepare(
    "SELECT c.id, c.status, c.result FROM commands c
     JOIN devices d ON c.device_id = d.id
     WHERE c.id = ? AND d.user_id IN ($idList)"
);
$stmt->bind_param('i', $command_id);
$stmt->execute();
$row = $stmt->get_result()->fetch_assoc();
$stmt->close();

if (!$row) {
    json_out(['ok' => false, 'error' => 'Not found'], 404);
}

json_out([
    'ok'     => true,
    'status' => $row['status'],
    'result' => $row['result'],
]);
