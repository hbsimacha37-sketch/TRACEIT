<?php
/**
 * sim_alert.php — called by the Flutter app when a SIM card change is detected.
 * Sends an SMS alert to all trusted numbers (or the device owner) and
 * updates devices.sim_iccid.
 *
 * POST body (JSON): { device_uid, new_number, iccid }
 * Response:         { ok: true } on success, { ok: false, error: "..." } on failure.
 */
require_once __DIR__ . '/../db.php';
require_once __DIR__ . '/../includes/functions.php';

cors_headers();

$in         = json_decode(file_get_contents('php://input'), true) ?? [];
$device_uid = clean($in['device_uid'] ?? '');
$new_number = clean($in['new_number'] ?? '');
$iccid      = clean($in['iccid'] ?? '');

if (!$device_uid) {
    json_out(['ok' => false, 'error' => 'Missing device_uid'], 400);
}

// Look up device and owner
$esc = $conn->real_escape_string($device_uid);
$dev = $conn->query(
    "SELECT d.id, d.device_name, d.lat, d.lng, d.last_seen, u.phone AS owner_phone
     FROM devices d
     JOIN users u ON u.id = d.user_id
     WHERE d.device_uid = '$esc'"
)->fetch_assoc();

if (!$dev) {
    json_out(['ok' => false, 'error' => 'Device not found'], 404);
}

$device_id   = (int)$dev['id'];
$device_name = $dev['device_name'];
$lat         = $dev['lat'];
$lng         = $dev['lng'];
$last_seen   = $dev['last_seen'];
$owner_phone = $dev['owner_phone'];

// Fetch trusted numbers
$trusted = [];
$res = $conn->query("SELECT phone FROM trusted_numbers WHERE device_id = $device_id");
while ($row = $res->fetch_assoc()) {
    $trusted[] = $row['phone'];
}

// Fall back to owner if no trusted numbers
$recipients = !empty($trusted) ? $trusted : [$owner_phone];

$display_number = (!empty($new_number)) ? $new_number : 'unknown';
$maps_url       = "https://maps.google.com/?q={$lat},{$lng}";
$message = "TRACEIT ALERT: SIM card changed on {$device_name}.\n"
         . "New number: {$display_number}\n"
         . "Last location: {$maps_url}\n"
         . "Time: {$last_seen}";

foreach ($recipients as $phone) {
    send_sms($phone, $message);
}

// Update devices.sim_iccid
if ($iccid) {
    $esc_iccid = $conn->real_escape_string($iccid);
    $conn->query("UPDATE devices SET sim_iccid = '$esc_iccid' WHERE id = $device_id");
}

json_out(['ok' => true]);
