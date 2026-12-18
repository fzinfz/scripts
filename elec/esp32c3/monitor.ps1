# Read the ESP32-C3 serial console (tty / COM port).
# Usage:
#   .\monitor.ps1           # auto-detect port via .\detect_esp.ps1
#   .\monitor.ps1 COM3      # specific port
#   Ctrl+]                  # exit the monitor

param(
    [Parameter(Position = 0)]
    [string]$Port
)

. (Join-Path $PSScriptRoot "lib.ps1")

$Port = Resolve-EspPort $Port
$idf  = Initialize-EspIdfEnv

# idf.py must run inside the project dir to find build/*.elf
Set-Location -Path (Join-Path $PSScriptRoot "blink")

Write-Host "Opening serial monitor on $Port (115200 8N1). Press Ctrl+] to quit."
Write-Host ""
& $idf.Python $idf.IdfPy -p $Port monitor
exit $LASTEXITCODE
