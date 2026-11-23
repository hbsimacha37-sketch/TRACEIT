<?php
/**
 * Send CORS headers that allow any requesting origin.
 * Called at the top of every API endpoint so the Flutter app and browser
 * dashboard can reach the server regardless of hostname/IP/tunnel URL.
 *
 * To restrict origins to a specific allowlist, replace the wildcard with:
 *   $allowed = ['https://yourdomain.com'];
 *   $origin  = $_SERVER['HTTP_ORIGIN'] ?? '';
 *   if (in_array($origin, $allowed, true)) {
 *       header('Access-Control-Allow-Origin: ' . $origin);
 *       header('Vary: Origin');
 *   }
 */
function cors_headers() {
    header('Access-Control-Allow-Origin: *');
    header('Access-Control-Allow-Methods: GET, POST, OPTIONS');
    header('Access-Control-Allow-Headers: Content-Type, ngrok-skip-browser-warning');
    // Respond to preflight immediately
    if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
        http_response_code(204);
        exit;
    }
}

function json_out($data, $code = 200) {
    http_response_code($code);
    header('Content-Type: application/json');
    echo json_encode($data);
    exit;
}

function generate_otp() {
    return str_pad(random_int(0, 999999), 6, '0', STR_PAD_LEFT);
}

function clean($v) {
    return htmlspecialchars(trim($v ?? ''), ENT_QUOTES, 'UTF-8');
}

function normalize_phone($phone) {
    $digits = preg_replace('/\D+/', '', $phone ?? '');
    if ($digits === '') return '';
    if (strlen($digits) === 12 && strpos($digits, '260') === 0) return $digits;
    if (strlen($digits) === 10 && $digits[0] === '0') return '260' . substr($digits, 1);
    if (strlen($digits) === 9) return '260' . $digits;
    return $digits;
}

/**
 * Return the de-duplicated array of user IDs allowed to act on the caller's
 * devices: the caller plus every account whose phone shares the same last-9
 * digits (handles 0976495351 / +260976495351 / 260976495351 format mismatches).
 * Used by both send_command.php and command_status.php so the two endpoints
 * agree on which devices a user owns.
 */
function owned_user_ids($conn, $uid) {
    $uid = (int)$uid;
    $userPhone = $conn->query("SELECT phone FROM users WHERE id=$uid")->fetch_assoc()['phone'] ?? '';
    $digits = preg_replace('/\D+/', '', $userPhone);
    $suffix = strlen($digits) >= 9 ? substr($digits, -9) : $digits;
    $relatedIds = [$uid];
    if ($suffix) {
        $likePattern = $conn->real_escape_string('%' . $suffix);
        $res = $conn->query("SELECT id FROM users WHERE phone LIKE '$likePattern'");
        while ($row = $res->fetch_assoc()) {
            $relatedIds[] = (int)$row['id'];
        }
    }
    return array_unique($relatedIds);
}

function send_sms($to, $msg) {
    if (!defined('SMS_ENABLED') || !SMS_ENABLED) {
        file_put_contents(__DIR__ . '/../sms.log', date('c') . " -> $to : $msg\n", FILE_APPEND);
        return true;
    }
    $url = 'https://api.africastalking.com/version1/messaging';
    $ch = curl_init($url);
    curl_setopt_array($ch, [
        CURLOPT_POST            => true,
        CURLOPT_RETURNTRANSFER  => true,
        CURLOPT_HTTPHEADER      => [
            'apiKey: ' . AT_API_KEY,
            'Content-Type: application/x-www-form-urlencoded'
        ],
        CURLOPT_POSTFIELDS => http_build_query([
            'username' => AT_USERNAME,
            'to'       => $to,
            'message'  => $msg
        ])
    ]);
    curl_exec($ch);
    curl_close($ch);
    return true;
}