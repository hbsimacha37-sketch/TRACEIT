<?php
// ================= TRACE IT CONFIG =================

// DB_HOST stays 'localhost' — this is a server-to-server connection between
// Apache and MySQL running on the same machine. It is NOT a client-facing URL
// and must NOT be changed to a network IP or dynamic value.
define('DB_HOST', 'localhost');
define('DB_USER', 'root');
define('DB_PASS', '');           // XAMPP default = empty
define('DB_NAME', 'traceit');

define('APP_NAME', 'TRACE IT');
$host = $_SERVER['HTTP_HOST'] ?? 'localhost';
$scheme = ((!empty($_SERVER['HTTPS']) && $_SERVER['HTTPS'] !== 'off') || ($_SERVER['SERVER_PORT'] ?? 80) == 443)
    ? 'https'
    : 'http';
$basePath = '/TRACEIT';
define('APP_URL', $scheme . '://' . $host . $basePath);
define('OTP_TTL',  300);         // 5 minutes
define('PING_INTERVAL', 60);     // seconds

// -----------------------------------------------------------------------
// SMS GATEWAY (Africa's Talking) — HOW TO ENABLE LIVE SMS
// -----------------------------------------------------------------------
// 1. Sign up at https://africastalking.com and create an application.
// 2. Copy your API key from the AT dashboard and replace 'YOUR_KEY' below.
// 3. Change AT_USERNAME from 'sandbox' to your production username (or keep
//    'sandbox' while testing on the AT sandbox environment).
// 4. Set SMS_ENABLED to true once your key is in place.
//
// Until SMS_ENABLED is true, all SMS calls are logged to storage/sms.log
// instead of being sent, so you can verify the full flow without a live key.
// -----------------------------------------------------------------------
define('SMS_ENABLED', false);    // set true in production
define('AT_USERNAME', 'sandbox');
define('AT_API_KEY',  'YOUR_KEY');

date_default_timezone_set('Africa/Lusaka');
session_start();
