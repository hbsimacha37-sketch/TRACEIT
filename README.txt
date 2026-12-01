TRACE IT — Project Structure
=============================

traceit/
├── index.php               ← Login page (OTP via SMS)
├── dashboard.php           ← Live map + device controls
├── install.php             ← Creates DB tables (run once, then delete)
├── logout.php              ← Destroys session, redirects to login
├── config.php              ← DB credentials + app settings
├── db.php                  ← MySQLi connection
├── .htaccess               ← Blocks directory listing & sensitive files
│
├── api/
│   ├── register.php        ← Device registers itself (Flutter → server)
│   ├── ping.php            ← Device pushes location / web polls status
│   ├── command.php         ← Device polls for pending commands
│   ├── ack.php             ← Device acknowledges command completion
│   └── send_command.php    ← Web dashboard sends a command to device
│
├── assets/
│   ├── style.css           ← App styles
│   └── app.js              ← Dashboard map + polling + command UI
│
├── includes/
│   ├── auth.php            ← Session guard (redirect if not logged in)
│   └── functions.php       ← Shared helpers: json_out, clean, send_sms, etc.
│
└── flutter_snippets/
    ├── register.dart       ← Flutter: register device with server
    └── ping.dart           ← Flutter: send location ping to server

SETUP
-----
1. Copy project to xampp/htdocs/TRACEIT
2. Edit config.php — set DB credentials if needed
3. Visit http://localhost/TRACEIT/install.php to create tables
4. Delete install.php
5. Visit http://localhost/TRACEIT/ to log in

PRODUCTION
----------
- Set SMS_ENABLED = true in config.php and provide AT_API_KEY
- Ensure uploads/ directory is writable (chmod 755)
- Remove or protect install.php after first run
