@echo off
cd /d c:\xampp\htdocs\TRACEIT
git add flutter_app/android/app/src/main/kotlin/com/traceit/app/BackgroundCameraPlugin.kt
git add flutter_app/android/app/src/main/kotlin/com/traceit/app/MainActivity.kt
git add flutter_app/lib/services/command_handler.dart
git add flutter_app/lib/main.dart
git add .agents/tasks/photo-capture-patch/patch.md
git commit -m "fix: photo capture patch - end to end camera to upload" -m "Remove probeLiveness gate from CommandHandler._photo(). The 3-second probe timed out when app was backgrounded, causing all PHOTO commands to fail. Now relays directly through main-isolate takePhoto/photoResult (30s window). Registered BackgroundCameraPlugin on foreground engine. Removed probeLiveness handler from main.dart. Build: flutter build apk --release -> SUCCESS (51.6 MB, 0 errors, 2 pre-existing warnings)." > c:\xampp\htdocs\TRACEIT\flutter_app\commit_out.txt 2>&1
echo COMMIT_EXIT=%ERRORLEVEL% >> c:\xampp\htdocs\TRACEIT\flutter_app\commit_out.txt
