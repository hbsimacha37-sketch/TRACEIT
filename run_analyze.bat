@echo off
cd /d c:\xampp\htdocs\TRACEIT\flutter_app
echo === flutter analyze === > c:\xampp\htdocs\TRACEIT\analyze2.log
C:\src\flutter\bin\flutter.bat analyze >> c:\xampp\htdocs\TRACEIT\analyze2.log 2>&1
echo ANALYZE_EXIT:%ERRORLEVEL% >> c:\xampp\htdocs\TRACEIT\analyze2.log
