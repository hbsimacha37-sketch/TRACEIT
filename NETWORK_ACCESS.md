# Accessing TRACEIT from Other Devices

## Same Local Network (e.g. phone on same WiFi)

1. Find the host machine's local IP address:
   - Windows: open Command Prompt and run `ipconfig`. Look for **IPv4 Address** under your active network adapter (e.g. `192.168.1.x`).
2. On the other device, open a browser and navigate to:
   ```
   http://<host-machine-ip>/TRACEIT/
   ```
   Example: `http://192.168.1.100/TRACEIT/`
3. Ensure Windows Firewall allows inbound connections on port 80 for Apache (`httpd.exe`).
   - Open **Windows Defender Firewall** → **Advanced Settings** → **Inbound Rules** → **New Rule** → **Program** → browse to `xampp\apache\bin\httpd.exe` → **Allow connection**.

## Exposing to the Internet (remote access)

Use a tunneling tool such as [ngrok](https://ngrok.com) or [Cloudflare Tunnel](https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/).

**ngrok (quickest option):**
```bash
ngrok http 80
```
ngrok will print a URL like `https://xxxx-xx-xx-xx.ngrok-free.app`. Use that URL to access the app from anywhere:
```
https://xxxx-xx-xx-xx.ngrok-free.app/TRACEIT/
```

All web app URLs (browser dashboard, API calls, photo results) are computed dynamically from the HTTP request, so they adapt automatically to whatever host the browser uses — no code changes needed.

## Flutter / Mobile App Server URL

The Flutter app in `flutter_app/lib/config.dart` holds the server base URL as a compile-time constant. Update `baseUrl` to match your current access method before building:

```dart
// flutter_app/lib/config.dart
class AppConfig {
  // Set to your current server URL:
  //   Local network:  'http://192.168.1.100/TRACEIT'
  //   ngrok tunnel:   'https://xxxx-xx-xx-xx.ngrok-free.app/TRACEIT'
  static const String baseUrl = 'https://your-server-url/TRACEIT';
  ...
}
```

Rebuild the APK after changing `baseUrl`:
```bash
cd flutter_app
flutter build apk --release
```

## Notes

- **Dynamic URL construction (web):** The PHP backend derives the host, scheme, and base path from the HTTP request (`$_SERVER['HTTP_HOST']`, `$_SERVER['HTTPS']`, `$_SERVER['SCRIPT_NAME']`). No code changes are needed when switching between localhost, a local IP, or a tunnel URL for browser access.
- **Database connection:** `DB_HOST` is set to `'localhost'` in `config.php`. This is a server-to-server connection between Apache and MySQL on the same machine — correct and intentional, never change it to a network IP.
- **CORS:** All API endpoints (`api/*.php`) send `Access-Control-Allow-Origin: *` so the Flutter app can reach them from any network. The browser dashboard makes same-origin requests and is unaffected.
- **PWA / Service Worker:** `sw.js` caches and intercepts only root-relative paths (`/TRACEIT/...`), so it works correctly regardless of the host the app is served from.
- **Manifest:** `manifest.json` uses `"start_url": "/TRACEIT/"` and `"scope": "/TRACEIT/"` (root-relative), so PWA installation works from any host.
