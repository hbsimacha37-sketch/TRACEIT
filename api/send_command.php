<?php
require_once __DIR__ . '/../db.php';
require_once __DIR__ . '/../includes/auth.php';
require_once __DIR__ . '/../includes/functions.php';

cors_headers();

$in  = json_decode(file_get_contents('php://input'), true) ?? [];
$id  = (int)($in['device_id'] ?? 0);
$cmd = strtoupper(clean($in['command'] ?? ''));
$pin = $in['pin'] ?? '';

$allowed = ['LOCK', 'RING', 'PHOTO', 'WIPE'];
if (!in_array($cmd, $allowed)) {
    json_out(['ok' => false, 'error' => 'Invalid command'], 400);
}

if (!$id || !$pin) {
    json_out(['ok' => false, 'error' => 'Missing device_id or PIN'], 400);
}

$uid = (int)$_SESSION['user_id'];

// Verify device belongs to this user or any account with the same normalized phone
$relatedIds = owned_user_ids($conn, $uid);
$idList = implode(',', $relatedIds);

$d = $conn->query("SELECT * FROM devices WHERE id=$id AND user_id IN ($idList)")->fetch_assoc();
if (!$d) {
    json_out(['ok' => false, 'error' => 'Device not found'], 404);
}

// Verify TRACE PIN
if (!password_verify($pin, $d['trace_pin'])) {
    json_out(['ok' => false, 'error' => 'Wrong PIN'], 403);
}

// Block duplicate pending/sent commands of the same type. Transaction + SELECT ... FOR
// UPDATE (FOR UPDATE placed after LIMIT, as in api/command.php) so two concurrent sends
// cannot both pass the check and double-insert. A 5-minute expiry first clears any stuck
// pending/sent row so a command whose device went offline can be re-issued.
$conn->begin_transaction();
try {
    // Expiry: a command not acknowledged within 5 minutes is failed and releases its slot.
    // Uses created_at (stable, no ON UPDATE); command.php's 90s retry uses updated_at, so the
    // two never conflict.
    $exp = $conn->prepare(
        "UPDATE commands SET status='failed', result=?
         WHERE device_id=? AND command=? AND status IN ('pending','sent')
         AND created_at < NOW() - INTERVAL 300 SECOND"
    );
    $expiredMsg = 'expired: no acknowledgement within 5 minutes';
    $exp->bind_param('sis', $expiredMsg, $id, $cmd);
    $exp->execute();
    $exp->close();

    // Any remaining pending/sent row is fresh and blocks re-issue.
    $dup = $conn->prepare(
        "SELECT id FROM commands
         WHERE device_id=? AND command=? AND status IN ('pending','sent')
         LIMIT 1 FOR UPDATE"
    );
    $dup->bind_param('is', $id, $cmd);
    $dup->execute();
    $dup->store_result();
    if ($dup->num_rows > 0) {
        $dup->close();
        $conn->commit();
        json_out(['ok' => false, 'error' => "A $cmd command is already pending for this device"]);
    }
    $dup->close();

    $stmt = $conn->prepare("INSERT INTO commands (device_id, command) VALUES (?,?)");
    $stmt->bind_param('is', $id, $cmd);
    $stmt->execute();
    $newCmdId = (int)$conn->insert_id;   // capture BEFORE commit() resets insert_id to 0
    $stmt->close();

    $conn->commit();
    json_out(['ok' => true, 'command_id' => $newCmdId]);
} catch (Exception $e) {
    $conn->rollback();
    json_out(['ok' => false, 'error' => 'db error']);
}
