<?php
require_once __DIR__ . '/db.php';
require_once __DIR__ . '/includes/functions.php';

$step = $_POST['step'] ?? 'phone';
$msg  = '';

if ($step === 'send_otp') {
    $phone = normalize_phone($_POST['phone'] ?? '');
    if (!preg_match('/^\+?\d{9,15}$/', $phone)) {
        $msg = "Enter a valid phone number (e.g. +260971234567)";
    } else {
        // Create user if not exists
        $stmt = $conn->prepare("INSERT IGNORE INTO users (phone) VALUES (?)");
        $stmt->bind_param('s', $phone);
        $stmt->execute();

        $code = generate_otp();
        $exp  = date('Y-m-d H:i:s', time() + OTP_TTL);
        $stmt = $conn->prepare("INSERT INTO otps (phone, code, expires_at) VALUES (?,?,?)");
        $stmt->bind_param('sss', $phone, $code, $exp);
        $stmt->execute();

        send_sms($phone, "TRACE IT code: $code");
        $_SESSION['pending_phone'] = $phone;
        $step = 'verify';
        $msg  = "OTP sent. (Dev mode: check sms.log)";
    }
}

if ($step === 'verify') {
    $phone = $_SESSION['pending_phone'] ?? '';
    $code  = clean($_POST['code'] ?? '');
    if ($code) {
        $stmt = $conn->prepare("SELECT id FROM otps WHERE phone=? AND code=? AND used=0 AND expires_at > NOW() ORDER BY id DESC LIMIT 1");
        $stmt->bind_param('ss', $phone, $code);
        $stmt->execute();
        $r = $stmt->get_result()->fetch_assoc();
        if ($r) {
            $conn->query("UPDATE otps SET used=1 WHERE id=" . (int)$r['id']);
            $u = $conn->query("SELECT id FROM users WHERE phone='" . $conn->real_escape_string($phone) . "'")->fetch_assoc();
            $_SESSION['user_id'] = $u['id'];
            $_SESSION['phone']   = $phone;
            header('Location: dashboard.php');
            exit;
        } else {
            $msg = "Invalid or expired OTP.";
        }
    }
}
?>
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>TRACE IT — Login</title>

  <!-- PWA manifest & theme -->
  <link rel="manifest" href="manifest.json">
  <meta name="theme-color" content="#0052FF">

  <!-- Mobile web-app capable -->
  <meta name="mobile-web-app-capable" content="yes">
  <meta name="apple-mobile-web-app-capable" content="yes">
  <meta name="apple-mobile-web-app-status-bar-style" content="default">
  <meta name="apple-mobile-web-app-title" content="TRACE IT">
  <link rel="apple-touch-icon" href="assets/icons/icon-192.png">

  <link rel="stylesheet" href="assets/style.css">
</head>
<body class="login-body">
  <div class="login-card">
    <div class="logo">📍 <span>TRACE IT</span></div>
    <p class="tag">Track. Lock. Recover. In Seconds.</p>

    <?php if ($msg): ?>
      <div class="alert"><?= clean($msg) ?></div>
    <?php endif; ?>

    <?php if ($step === 'verify'): ?>
      <form method="post">
        <input type="hidden" name="step" value="verify">
        <p class="small">Enter the 6-digit code sent to <b><?= clean($_SESSION['pending_phone']) ?></b></p>
        <input type="text" name="code" placeholder="••••••" maxlength="6" autocomplete="one-time-code" required autofocus>
        <button class="btn-primary" type="submit">VERIFY</button>
      </form>
    <?php else: ?>
      <form method="post">
        <input type="hidden" name="step" value="send_otp">
        <input type="tel" name="phone" placeholder="+260971234567" required autofocus>
        <button class="btn-primary" type="submit">SEND OTP</button>
      </form>
    <?php endif; ?>
  </div>
</body>
<!-- Service Worker registration -->
<script>
  if ('serviceWorker' in navigator) {
    window.addEventListener('load', function () {
      navigator.serviceWorker.register('sw.js')
        .catch(function (err) { console.warn('SW registration failed:', err); });
    });
  }
</script>
</html>
