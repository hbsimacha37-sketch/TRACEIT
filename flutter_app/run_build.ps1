$ErrorActionPreference = 'Continue'
Set-Location "c:\xampp\htdocs\TRACEIT\flutter_app"

Write-Output "=== flutter pub get ==="
flutter pub get
Write-Output "pub get exit: $LASTEXITCODE"

Write-Output "=== flutter analyze ==="
flutter analyze
Write-Output "analyze exit: $LASTEXITCODE"

Write-Output "=== flutter build apk --debug ==="
flutter build apk --debug
Write-Output "build exit: $LASTEXITCODE"
