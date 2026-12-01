<?php
require_once __DIR__ . '/../db.php';
$sql = "ALTER TABLE devices ADD COLUMN IF NOT EXISTS sim_iccid VARCHAR(22) NULL";
$conn->query($sql);
echo $conn->error ? 'Error: ' . $conn->error : 'OK: sim_iccid column added (or already exists)';
