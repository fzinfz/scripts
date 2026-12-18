# Flash ESP32-C3 blink firmware (manual run).
# Usage:
#   .\flash.ps1            # auto-detect port via ..\detect_esp.ps1 -All -Json
#   .\flash.ps1 COM3       # flash to a specific port
#   .\flash.ps1 -Port COM3

param(
    [Parameter(Position = 0)]
    [string]$Port
)

$ErrorActionPreference = "Stop"

# ---------------------------------------------------------------- auto-detect --
function Resolve-FlashPort {
    $detect = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot "..\detect_esp.ps1"))
    if (-not (Test-Path -LiteralPath $detect)) {
        throw "detect_esp.ps1 not found at $detect"
    }

    Write-Host "Detecting ESP port (detect_esp.ps1 -All -Json) ..."
    $raw = & $detect -All -Json | Out-String
    $exitCode = $LASTEXITCODE

    if ([string]::IsNullOrWhiteSpace($raw)) {
        throw "detect_esp.ps1 returned no output (exit code $exitCode)."
    }

    try {
        $data = $raw | ConvertFrom-Json
    }
    catch {
        throw "detect_esp.ps1 output is not valid JSON. Output was:`n$raw"
    }

    $devices = @()
    if ($data.Devices) { $devices = @($data.Devices) }

    # Prefer fully-identified devices; accept "partial" only if nothing else.
    $found = @($devices | Where-Object { $_.Status -eq "OK" })
    if ($found.Count -eq 0) {
        $found = @($devices | Where-Object { $_.Status -eq "partial" })
    }

    if ($found.Count -eq 1) {
        $d = $found[0]
        $chip = if ($d.Chip) { $d.Chip } else { "ESP" }
        Write-Host ("Auto-detected {0} ({1})" -f $d.Port, $chip) -ForegroundColor Green
        return $d.Port
    }

    if ($found.Count -gt 1) {
        $list = ($found | ForEach-Object { "{0} ({1})" -f $_.Port, $_.Chip }) -join ", "
        throw "Multiple ESP devices found: $list. Specify one, e.g. -Port $($found[0].Port)"
    }

    $details = ($devices | ForEach-Object { "{0}: {1}" -f $_.Port, $_.Error }) -join "; "
    if ($details) {
        throw "No ESP device detected. $details"
    }
    throw "No ESP device detected. Use a data cable, close any serial monitor, then retry."
}

if ([string]::IsNullOrWhiteSpace($Port)) {
    $Port = Resolve-FlashPort
}

# ------------------------------------------------------------------ toolchain --
# ESP-IDF install (see ..\AGETNS.md)
$IdfPath   = "C:\esp\v6.1.1\esp-idf"
$ToolsPath = "C:\Espressif\tools"
$PyVenv    = "C:\Espressif\tools\python\v6.1.1\venv"
$Python    = Join-Path $PyVenv "Scripts\python.exe"
$IdfPy     = Join-Path $IdfPath "tools\idf.py"

if (-not (Test-Path $IdfPy)) {
    throw "idf.py not found at $IdfPy — check IDF install path."
}
if (-not (Test-Path $Python)) {
    throw "IDF Python not found at $Python — check IDF tools path."
}

# Locate toolchain pieces (version folders vary by IDF install)
function Find-ToolDir {
    param([string]$Root, [string]$ExeName)
    $hit = Get-ChildItem -Path $Root -Recurse -Filter $ExeName -ErrorAction SilentlyContinue |
           Select-Object -First 1
    if (-not $hit) { throw "Tool '$ExeName' not found under $Root" }
    return $hit.Directory.FullName
}

$cmakeDir  = Find-ToolDir (Join-Path $ToolsPath "cmake")          "cmake.exe"
$ninjaDir  = Find-ToolDir (Join-Path $ToolsPath "ninja")          "ninja.exe"
$riscvDir  = Find-ToolDir (Join-Path $ToolsPath "riscv32-esp-elf") "riscv32-esp-elf-gcc.exe"

$env:IDF_PATH              = $IdfPath
$env:IDF_TOOLS_PATH        = $ToolsPath
$env:IDF_PYTHON_ENV_PATH   = $PyVenv
$env:ESP_IDF_VERSION       = "6.1.1"
$env:PYTHON                = $Python

$env:Path = @(
    (Join-Path $PyVenv "Scripts")
    (Join-Path $ToolsPath "python")
    $cmakeDir
    $ninjaDir
    (Join-Path $ToolsPath "idf-exe")
    $riscvDir
    (Join-Path $IdfPath "tools")
    $env:Path
) -join ";"

Set-Location -Path $PSScriptRoot

Write-Host "Flashing esp32c3_blink to $Port ..."
& $Python $IdfPy -p $Port flash
if ($LASTEXITCODE -ne 0) {
    Write-Error "Flash failed (exit code $LASTEXITCODE). Is the board on $Port and in download mode?"
    exit $LASTEXITCODE
}

Write-Host "Done. Board on $Port should now be blinking on GPIO8."
