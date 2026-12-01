# TRACE IT — Flutter Mobile App

The Android app that pairs with the TRACE IT PHP dashboard.  
It runs silently in the background, sends GPS location every 60 seconds,
and executes remote commands (LOCK, RING, PHOTO, WIPE) sent from the web dashboard.

---

## Prerequisites

| Tool | Version | Download |
|------|---------|----------|
| Flutter SDK | 3.19 or later | https://flutter.dev/docs/get-started/install |
| Android Studio | Latest | https://developer.android.com/studio |
| Android device or emulator | Android 8.0+ (API 26+) | — |
| Java JDK | 17 | Bundled with Android Studio |

---

## 1. Install Flutter

Follow the official guide for Windows:  
https://docs.flutter.dev/get-started/install/windows

Quick check — run this in a terminal:
```
flutter doctor
```
All items should show ✅ (ignore Chrome/web items).

---

## 2. Add the alarm sound

The RING command plays an alarm sound from `assets/alarm.mp3`.

1. Download any short alarm MP3 (e.g. from https://mixkit.co/free-sound-effects/alarm/)
2. Rename it to `alarm.mp3`
3. Copy it to `flutter_app/assets/alarm.mp3`
4. Delete `assets/alarm.mp3.placeholder`

---

## 3. Configure your server URL

Open `lib/screens/setup_screen.dart` and update the default server URL
to match your machine's local IP address:

```dart
final _serverCtrl = TextEditingController(text: 'http://192.168.1.x/TRACEIT');
```

To find your PC's local IP:
- Open Command Prompt → type `ipconfig`
- Look for **IPv4 Address** under your Wi-Fi adapter (e.g. `192.168.1.105`)

Your phone and PC must be on the **same Wi-Fi network**.

---

## 4. Build and install

### Option A — Connect a physical Android phone (recommended)

1. On your phone: go to **Settings → Developer Options → enable USB Debugging**
2. Connect phone via USB
3. Run:
```
cd flutter_app
flutter pub get
flutter run
```

### Option B — Build an APK and install manually

```
cd flutter_app
flutter pub get
flutter build apk --release
```

The APK will be at:
```
flutter_app\build\app\outputs\flutter-apk\app-release.apk
```

Copy it to your phone and install it (you may need to allow "Install from unknown sources").

---

## 5. Setup the app on your phone

When you open the app for the first time:

1. **Server URL** — enter `http://YOUR_PC_IP/TRACEIT` (e.g. `http://192.168.1.105/TRACEIT`)
2. **Phone number** — the same number you use to log into the web dashboard
3. **Device name** — anything you like (e.g. "My Samsung A12")
4. **TRACE PIN** — a PIN you'll use from the dashboard to send commands
5. **Trusted numbers** — optional backup numbers (one per line)
6. Tap **REGISTER DEVICE**

The app will register with your server and start tracking immediately.

---

## 6. Verify it's working

1. Open your web dashboard: `http://localhost/TRACEIT/`
2. Log in with your phone number
3. Your device should now appear with a map and battery/accuracy info
4. The map updates every 15 seconds on the dashboard

---

## Commands from the dashboard

| Command | What happens on the phone |
|---------|--------------------------|
| 🔒 LOCK | Shows a full-screen lock notification |
| 🔔 RING | Plays alarm sound for 30 seconds |
| 📸 PHOTO | Takes a silent front-camera photo, uploads to server |
| ⚠️ WIPE | Shows a wipe warning notification |

> **Note:** LOCK and WIPE show prominent notifications. A true device lock/wipe
> requires Device Administrator privileges. To enable this, go to:
> **Settings → Security → Device Admin Apps → TRACE IT → Activate**

---

## Troubleshooting

**"Registration failed" on setup**  
- Make sure XAMPP Apache + MySQL are running  
- Check the server URL includes the correct IP and folder name  
- Ensure your phone and PC are on the same Wi-Fi  

**No location on dashboard**  
- Grant "Allow all the time" location permission to the app  
- Check Settings → Apps → TRACE IT → Permissions → Location → Allow all the time  

**App stops tracking when screen is off**  
- Go to Settings → Battery → TRACE IT → set to "Unrestricted" or disable battery optimization  

**Camera permission denied for PHOTO**  
- Go to Settings → Apps → TRACE IT → Permissions → Camera → Allow  
