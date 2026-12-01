@echo off
cd /d "c:\xampp\htdocs\TRACEIT\flutter_app"
flutter pub get > build_pub.log 2>&1
flutter build appbundle --release > build_out.log 2>&1
echo EXIT_CODE=%ERRORLEVEL% >> build_out.log
