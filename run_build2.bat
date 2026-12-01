@echo off
cd /d c:\xampp\htdocs\TRACEIT\flutter_app

echo === flutter analyze === > c:\xampp\htdocs\TRACEIT\build_out2.log
C:\src\flutter\bin\flutter.bat analyze >> c:\xampp\htdocs\TRACEIT\build_out2.log 2>&1
echo ANALYZE_EXIT:%ERRORLEVEL% >> c:\xampp\htdocs\TRACEIT\build_out2.log

echo === flutter build apk --debug === >> c:\xampp\htdocs\TRACEIT\build_out2.log
C:\src\flutter\bin\flutter.bat build apk --debug >> c:\xampp\htdocs\TRACEIT\build_out2.log 2>&1
echo BUILD_EXIT:%ERRORLEVEL% >> c:\xampp\htdocs\TRACEIT\build_out2.log
