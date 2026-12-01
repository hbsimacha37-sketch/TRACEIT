@echo off
cd /d c:\xampp\htdocs\TRACEIT\flutter_app
echo === flutter build apk --debug === > c:\xampp\htdocs\TRACEIT\build_apk.log
C:\src\flutter\bin\flutter.bat build apk --debug >> c:\xampp\htdocs\TRACEIT\build_apk.log 2>&1
echo BUILD_EXIT:%ERRORLEVEL% >> c:\xampp\htdocs\TRACEIT\build_apk.log
