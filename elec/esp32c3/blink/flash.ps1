# Flash ESP32-C3 blink firmware (manual run).
# Usage:
#   .\flash.ps1            # auto-detect port via ..\detect_esp.ps1 -All -Json
#   .\flash.ps1 COM3       # flash to a specific port
#   .\flash.ps1 -Port COM3

param(
    [Parameter(Position = 0)]
    [string]$Port
)

. (Join-Path $PSScriptRoot "..\lib.ps1")

$Port = Resolve-EspPort $Port
$idf  = Initialize-EspIdfEnv

Set-Location -Path $PSScriptRoot

Write-Host "Flashing esp32c3_blink to $Port ..."
& $idf.Python $idf.IdfPy -p $Port flash
if ($LASTEXITCODE -ne 0) {
    Write-Error "Flash failed (exit code $LASTEXITCODE). Is the board on $Port and in download mode?"
    exit $LASTEXITCODE
}

Write-Host "Done. Board on $Port should now be blinking on GPIO8."
