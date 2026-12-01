<?php
require_once __DIR__ . '/config.php';

// Connect without selecting a DB first, so a missing DB gives a clear message.
$conn = new mysqli(DB_HOST, DB_USER, DB_PASS);
if ($conn->connect_error) {
    die("<b>MySQL connection failed:</b> " . htmlspecialchars($conn->connect_error, ENT_QUOTES, 'UTF-8') .
        "<br>Make sure Apache and MySQL are running in XAMPP.");
}

$conn->set_charset('utf8mb4');

if (!$conn->select_db(DB_NAME)) {
    die("<b>Database '" . htmlspecialchars(DB_NAME, ENT_QUOTES, 'UTF-8') . "' not found.</b><br>" .
        "Please run <a href='" . htmlspecialchars(APP_URL, ENT_QUOTES, 'UTF-8') . "/install.php'>install.php</a> first to create it.");
}
