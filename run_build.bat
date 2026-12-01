@echo off
cd /d c:\xampp\htdocs\TRACEIT\flutter_app
echo === flutter pub get === > c:\xampp\htdocs\TRACEIT\build_out.log 2>&1
C:\src\flutter\bin\flutter.bat pub get >> c:\xampp\htdocs\TRACEIT\build_out.log 2>&1
echo PUB_GET_EXIT:%ERRORLEVEL% >> c:\xampp\htdocs\TRACEIT\build_out.log

echo === flutter analyze === >> c:\xampp\htdocs\TRACEIT\build_out.log 2>&1
C:\src\flutter\bin\flutter.bat analyze >> c:\xampp\htdocs\TRACEIT\build_out.log 2>&1
echo ANALYZE_EXIT:%ERRORLEVEL% >> c:\xampp\htdocs\TRACEIT\build_out.log

echo === flutter build apk --debug === >> c:\xampp\htdocs\TRACEIT\build_out.log 2>&1
C:\src\flutter\bin\flutter.bat build apk --debug >> c:\xampp\htdocs\TRACEIT\build_out.log 2>&1
echo BUILD_EXIT:%ERRORLEVEL% >> c:\xampp\htdocs\TRACEIT\build_out.log
