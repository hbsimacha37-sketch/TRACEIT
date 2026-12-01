<?php
require_once __DIR__ . '/../../db.php';

$sql = file_get_contents(__DIR__ . '/add_admin_active.sql');
if ($conn->query($sql)) {
    echo "Migration applied successfully.\n";
} else {
    echo "Migration failed: " . $conn->error . "\n";
}
