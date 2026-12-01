Set-Location "c:\xampp\htdocs\TRACEIT\flutter_app"

$log = "c:\xampp\htdocs\TRACEIT\build_out.log"
"=== flutter pub get ===" | Out-File $log

& "C:\src\flutter\bin\flutter.bat" pub get 2>&1 | Tee-Object -Append -FilePath $log
"PUB_GET_EXIT:$LASTEXITCODE" | Out-File -Append $log

"=== flutter analyze ===" | Out-File -Append $log
& "C:\src\flutter\bin\flutter.bat" analyze 2>&1 | Tee-Object -Append -FilePath $log
"ANALYZE_EXIT:$LASTEXITCODE" | Out-File -Append $log

"=== flutter build apk --debug ===" | Out-File -Append $log
& "C:\src\flutter\bin\flutter.bat" build apk --debug 2>&1 | Tee-Object -Append -FilePath $log
"BUILD_EXIT:$LASTEXITCODE" | Out-File -Append $log
