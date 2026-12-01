<?php
if (session_status() === PHP_SESSION_NONE) session_start();
require_once __DIR__ . '/../db.php';
require_once __DIR__ . '/../includes/functions.php';

cors_headers();

// Dashboard endpoint — the browser runs inside the authed dashboard page, so
// require the session and scope the lookup to devices the caller owns. This
// stops a sequential command_id from being used to read other users' photos.
if (empty($_SESSION['user_id'])) {
    json_out(['ok' => false, 'error' => 'Unauthorized'], 401);
}

$uid = (int)$_SESSION['user_id'];
$cid = (int)($_GET['command_id'] ?? 0);
if (!isset($_GET['command_id']) || $_GET['command_id'] === '' || $cid === 0) {
    json_out(['ok' => false, 'error' => 'Missing command_id'], 400);
}

$relatedIds = owned_user_ids($conn, $uid);
$idList = implode(',', $relatedIds);

$row = $conn->query(
    "SELECT c.id, c.status, c.result FROM commands c
     JOIN devices d ON c.device_id = d.id
     WHERE c.id = $cid AND c.command = 'PHOTO' AND d.user_id IN ($idList)"
)->fetch_assoc();

if (!$row) {
    json_out(['ok' => false, 'error' => 'Not found'], 404);
}

if ($row['status'] !== 'done') {
    // Surface a 'failed' command distinctly so the dashboard can stop polling
    // and tell the user, instead of polling silently until the timeout.
    if ($row['status'] === 'failed') {
        json_out(['ok' => false, 'failed' => true, 'result' => $row['result'] ?? '']);
    }
    // pending or sent — tell the dashboard to keep polling
    json_out(['ok' => false, 'pending' => true]);
}

$path = __DIR__ . '/../uploads/photo_' . $cid . '.jpg';
if (!file_exists($path)) {
    json_out(['ok' => false, 'error' => 'Photo file not found']);
}

// Build an absolute URL so the browser can resolve it regardless of
// which page hosts the img element.  APP_URL is set in config.php (via
// db.php) using SCRIPT_NAME, which here points to /TRACEIT/api/…, so we
// strip the trailing /api segment to get the project root URL.
$projectUrl = rtrim(preg_replace('#/api$#', '', rtrim(APP_URL, '/')), '/');

json_out([
    'ok'        => true,
    'photo_url' => $projectUrl . '/uploads/photo_' . $cid . '.jpg',
]);
