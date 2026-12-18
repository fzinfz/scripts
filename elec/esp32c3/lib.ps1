# Shared helpers for ESP32-C3 scripts (flash.ps1, monitor.ps1).
# Dot-source from a caller:
#   . (Join-Path $PSScriptRoot "lib.ps1")       # from elec\esp32c3\*.ps1
#   . (Join-Path $PSScriptRoot "..\lib.ps1")    # from elec\esp32c3\blink\*.ps1

$ErrorActionPreference = "Stop"

# Folder that holds detect_esp.ps1 (this file's own folder)
$script:EspRoot = Split-Path -Parent $MyInvocation.MyCommand.Path

# ESP-IDF install (see AGETNS.md)
$script:IdfPath   = "C:\esp\v6.1.1\esp-idf"
$script:ToolsPath = "C:\Espressif\tools"
$script:PyVenv    = "C:\Espressif\tools\python\v6.1.1\venv"

function Find-ToolDir {
    param([string]$Root, [string]$ExeName)
    $hit = Get-ChildItem -Path $Root -Recurse -Filter $ExeName -ErrorAction SilentlyContinue |
           Select-Object -First 1
    if (-not $hit) { throw "Tool '$ExeName' not found under $Root" }
    return $hit.Directory.FullName
}

# Return $Port when set; otherwise auto-detect via detect_esp.ps1 -All -Json.
function Resolve-EspPort {
    param([string]$Port)

    if (-not [string]::IsNullOrWhiteSpace($Port)) {
        return $Port
    }

    $detect = Join-Path $script:EspRoot "detect_esp.ps1"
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

# Set IDF env vars + PATH for this process. Returns {Python, IdfPy}.
function Initialize-EspIdfEnv {
    $python = Join-Path $script:PyVenv "Scripts\python.exe"
    $idfPy  = Join-Path $script:IdfPath "tools\idf.py"

    if (-not (Test-Path $idfPy)) {
        throw "idf.py not found at $idfPy — check IDF install path."
    }
    if (-not (Test-Path $python)) {
        throw "IDF Python not found at $python — check IDF tools path."
    }

    $cmakeDir = Find-ToolDir (Join-Path $script:ToolsPath "cmake")           "cmake.exe"
    $ninjaDir = Find-ToolDir (Join-Path $script:ToolsPath "ninja")           "ninja.exe"
    $riscvDir = Find-ToolDir (Join-Path $script:ToolsPath "riscv32-esp-elf") "riscv32-esp-elf-gcc.exe"

    $env:IDF_PATH            = $script:IdfPath
    $env:IDF_TOOLS_PATH      = $script:ToolsPath
    $env:IDF_PYTHON_ENV_PATH = $script:PyVenv
    $env:ESP_IDF_VERSION     = "6.1.1"
    $env:PYTHON              = $python

    $env:Path = @(
        (Join-Path $script:PyVenv "Scripts")
        (Join-Path $script:ToolsPath "python")
        $cmakeDir
        $ninjaDir
        (Join-Path $script:ToolsPath "idf-exe")
        $riscvDir
        (Join-Path $script:IdfPath "tools")
        $env:Path
    ) -join ";"

    return [pscustomobject]@{
        Python = $python
        IdfPy  = $idfPy
    }
}
