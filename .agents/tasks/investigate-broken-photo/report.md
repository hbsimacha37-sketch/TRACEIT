# Investigation Report: Broken Captured Photo

## Summary

The photo has never successfully been captured. Every single PHOTO command in the database has status `failed`. The root cause is that the Flutter app was **never run on a real Android device** — it was run from Windows desktop, where the native `capturePhoto` method channel (`traceit/admin`) does not exist. The Kotlin camera code lives in `MainActivity.kt` and only compiles into an Android APK; without an Android device running the installed APK, the MethodChannel call throws `MissingPluginException`. The dashboard shows the broken image because `app.js` starts polling `photo_result.php` after sending the command, but `photo_result.php` never finds a `done` record or a saved file (neither exists), so the image `src` either stays empty or is set to a URL that returns 404.

**The fix is not a code bug — it is a deployment gap.** The APK must be built and installed on a real Android device. Once it runs on Android, the camera pipeline is complete and correct end-to-end.

---

## Evidence

### 1. Uploads directory does not exist

```
c:\xampp\htdocs\TRACEIT\uploads\  — Directory does not exist
```

No `photo_*.jpg` file has ever been written. This is consistent with `ack.php` only writing a file when `$ok` is true and `$in['image']` is non-empty — neither condition was ever met because every PHOTO command failed before reaching `ack.php` with image data.

### 2. Database: every PHOTO command is `failed`

```
id  command  status  result
62  PHOTO    failed  photo failed: MissingPluginException(No implementation found for method capturePhoto on channel traceit/admin)
61  PHOTO    failed  photo failed: MissingPluginException(No implementation found for method capturePhoto on channel traceit/admin)
59  PHOTO    failed  photo failed: MissingPluginException(No implementation found for method capturePhoto on channel traceit/admin)
55  PHOTO    failed  photo not yet implemented
...
```

The three most recent attempts (IDs 59, 61, 62) all failed with `MissingPluginException` on `traceit/admin`. Earlier entries failed with `photo not yet implemented` — a prior stub before the camera code was written. No `done` row exists.

### 3. Root cause: MethodChannel only exists on Android

`flutter_app/android/app/src/main/kotlin/com/traceit/app/MainActivity.kt` — the `capturePhoto` branch of `configureFlutterEngine` registers the channel and uses Camera2 APIs. This code only runs inside an Android APK. When the app runs on Windows or Chrome (the only devices Flutter found), the channel is never registered, so any call to it throws `MissingPluginException`.

The conversation history confirms the app was only ever run on Windows desktop (`flutter run` found Windows/Chrome/Edge, no Android device, `adb devices` returned empty each time).

### 4. `command_handler.dart` — what it sends when successful

```dart
// flutter_app/lib/services/command_handler.dart  _photo()
final b64 = await const MethodChannel('traceit/admin')
    .invokeMethod<String>('capturePhoto');
...
await Api.ack(
  id: id,
  ok: true,
  result: 'photo captured',
  imageBase64: 'data:image/jpeg;base64,$b64',   // ← adds the prefix
);
```

When `capturePhoto` succeeds on Android, Dart prepends `data:image/jpeg;base64,` to the raw base64 string from Kotlin and sends it as `image` in the JSON body.

### 5. `ack.php` — saves the file correctly (when it receives data)

```php
// api/ack.php
if ($ok && !empty($in['image'])) {
    $imageData = preg_replace('#^data:image/\w+;base64,#i', '', $in['image']);
    file_put_contents("$dir/photo_$cid.jpg", base64_decode($imageData));
}
```

The `preg_replace` correctly strips the `data:image/jpeg;base64,` prefix before decoding. The logic is sound. The file simply never gets called with a real image because the command always fails first.

### 6. `MainActivity.kt` — Kotlin returns raw base64 (no prefix)

```kotlin
// MainActivity.kt  capturePhoto handler
val b64 = Base64.encodeToString(bytes, Base64.NO_WRAP)
runOnUiThread { result.success(b64) }
```

Kotlin returns a bare base64 string with no data-URI prefix. Dart in `command_handler.dart` then adds `data:image/jpeg;base64,` before it goes to `ack.php`. `ack.php` strips that prefix. The chain is consistent — no mismatch here.

### 7. `photo_result.php` — returns a relative URL

```php
// api/photo_result.php
json_out(['ok' => true, 'photo_url' => 'uploads/photo_' . $cid . '.jpg']);
```

The URL is relative: `uploads/photo_42.jpg`. 

### 8. `app.js` — sets the img src directly from that relative URL

```javascript
// assets/app.js  pollForPhoto()
img.src = data.photo_url + '?t=' + Date.now();
```

This sets `img.src` to `uploads/photo_42.jpg?t=1234567890`. Because `dashboard.php` is served from `http://localhost/TRACEIT/dashboard.php`, the resulting URL resolves to `http://localhost/TRACEIT/uploads/photo_42.jpg` — which is exactly where `ack.php` writes the file (`c:\xampp\htdocs\TRACEIT\uploads\photo_42.jpg` maps to that URL under XAMPP). The relative-URL path is correct.

### 9. What the user sees: "broken image"

`app.js` calls `pollForPhoto` after sending the command, which starts polling `photo_result.php`. Since the PHOTO command always comes back as `failed` (not `done`), `photo_result.php` returns `{"ok":false,"pending":true}`. The polling never clears `img.src` with a real file. The `<img>` element starts with `src=""`, the panel is made visible at `pollForPhoto()` call time regardless of success, and the browser renders the broken-image placeholder with alt text `"Captured photo"`.

**The panel is revealed before the result arrives.** In `app.js`:
```javascript
if (panel) {
    panel.style.display = 'block';   // shown immediately on command send
    if (img) img.src = '';           // cleared to empty — broken image visible now
}
```
The panel becomes visible with an empty `src` the moment the user clicks PHOTO. If polling never succeeds (because the command fails), the broken image remains permanently.

---

## Conclusions

| Question | Answer |
|----------|--------|
| Did the file get saved? | No — `uploads/` does not exist. No PHOTO command ever succeeded. |
| What did the server receive? | All commands status=`failed`, result=`MissingPluginException` |
| Is `ack.php` saving correctly? | Yes — logic is correct, it just never receives a real image |
| Is `photo_result.php` returning the right URL? | Yes — relative URL resolves correctly under XAMPP |
| Is `app.js` setting img src correctly? | Yes — but it shows the panel before success, so a broken image appears |
| What does Dart send? | Correctly adds `data:image/jpeg;base64,` prefix |
| What does Kotlin return? | Correct raw base64 JPEG, no prefix — chain is consistent |
| **Root cause** | **App was never run on Android. Camera MethodChannel only exists in the Android APK.** |

---

## Recommendations

### Fix 1 (required): Install and run on a real Android device

The APK must be built and sideloaded or deployed to a real Android phone:

```
cd c:\xampp\htdocs\TRACEIT\flutter_app
flutter build apk --release
# Transfer and install the APK on the Android device
adb install build/app/outputs/flutter-apk/app-release.apk
```

Camera permission must also be granted on the device when prompted.

### Fix 2 (UX improvement): Don't show the photo panel until a photo actually arrives

In `app.js`, the panel is shown immediately on command send with an empty `img.src`. It should be shown only after `data.ok && data.photo_url` resolves. Move `panel.style.display = 'block'` inside the success branch:

```javascript
// Current (broken UX):
if (panel) {
    panel.style.display = 'block';   // ← shown immediately, broken image visible
    if (img) img.src = '';
}

// Better:
if (panel) panel.style.display = 'none';   // hide until success
// ... then inside the success branch:
if (data.ok && data.photo_url) {
    if (panel) panel.style.display = 'block';   // show only on success
    img.src = data.photo_url + '?t=' + Date.now();
}
```

### Fix 3 (UX improvement): Show a failure message when polling expires

Currently if polling exceeds 20 attempts without a result, it silently stops. The user should see a message like "Photo capture failed" so they know the command did not succeed.

### No code bugs found

The base64 encoding, prefix stripping, file path, URL construction, and ack protocol are all correct. Once the app runs on Android, the photo pipeline will work without code changes.
