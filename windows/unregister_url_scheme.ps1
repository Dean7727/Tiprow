# Unregister tiprow:// URL scheme from Windows

$urlScheme = "tiprow"
$keyPath = "HKCU:\Software\Classes\$urlScheme"

Write-Host "Unregistering tiprow:// URL scheme..." -ForegroundColor Cyan

try {
    if (Test-Path $keyPath) {
        Remove-Item -Path $keyPath -Recurse -Force
        Write-Host "Successfully unregistered tiprow:// URL scheme!" -ForegroundColor Green
    } else {
        Write-Host "URL scheme was not registered." -ForegroundColor Yellow
    }
} catch {
    Write-Host "Error unregistering URL scheme: $_" -ForegroundColor Red
    exit 1
}
