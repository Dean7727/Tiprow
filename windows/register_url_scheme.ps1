# Register tiprow:// URL scheme for Windows
# Run this script as Administrator after building the app

param(
    [string]$AppPath = ""
)

# If no app path provided, try to find it
if ($AppPath -eq "") {
    $buildPath = Join-Path $PSScriptRoot "..\build\windows\x64\runner\Release\tiprow.exe"
    if (Test-Path $buildPath) {
        $AppPath = (Resolve-Path $buildPath).Path
    } else {
        $devPath = Join-Path $PSScriptRoot "..\build\windows\x64\runner\Debug\tiprow.exe"
        if (Test-Path $devPath) {
            $AppPath = (Resolve-Path $devPath).Path
        } else {
            Write-Host "Error: Could not find tiprow.exe" -ForegroundColor Red
            Write-Host "Please provide the path to tiprow.exe as a parameter:" -ForegroundColor Yellow
            Write-Host "  .\register_url_scheme.ps1 -AppPath 'C:\path\to\tiprow.exe'" -ForegroundColor Yellow
            exit 1
        }
    }
}

Write-Host "Registering tiprow:// URL scheme..." -ForegroundColor Cyan
Write-Host "App path: $AppPath" -ForegroundColor Gray

# Create registry entries
$urlScheme = "tiprow"
$keyPath = "HKCU:\Software\Classes\$urlScheme"

try {
    # Create the main key
    New-Item -Path $keyPath -Force | Out-Null
    Set-ItemProperty -Path $keyPath -Name "(Default)" -Value "URL:Tiprow Protocol"
    Set-ItemProperty -Path $keyPath -Name "URL Protocol" -Value ""

    # Create DefaultIcon key
    $iconPath = "$keyPath\DefaultIcon"
    New-Item -Path $iconPath -Force | Out-Null
    Set-ItemProperty -Path $iconPath -Name "(Default)" -Value "`"$AppPath`",0"

    # Create shell\open\command key
    $commandPath = "$keyPath\shell\open\command"
    New-Item -Path $commandPath -Force | Out-Null
    Set-ItemProperty -Path $commandPath -Name "(Default)" -Value "`"$AppPath`" `"%1`""

    Write-Host "Successfully registered tiprow:// URL scheme!" -ForegroundColor Green
    Write-Host ""
    Write-Host "You can now use tiprow://callback?token=xxx to open the app" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "To test, run:" -ForegroundColor Yellow
    Write-Host "  Start-Process 'tiprow://callback?token=test'" -ForegroundColor Gray
} catch {
    Write-Host "Error registering URL scheme: $_" -ForegroundColor Red
    exit 1
}
