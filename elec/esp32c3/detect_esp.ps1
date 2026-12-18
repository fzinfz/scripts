# Detect ESP devices on local serial ports and report the exact chip type.
#
# How it works:
#   1) Enumerate COM ports (WMI) and read their USB VID/PID, so USB-serial
#      bridges used by ESP boards (CP210x / CH34x / FTDI) and Espressif's own
#      native USB-Serial-JTAG (VID 0x303A) can be probed first.
#   2) For every candidate port, run `esptool flash-id`, which performs the
#      bootloader sync handshake. Only a real ESP answers, and its reply
#      carries the chip family, silicon revision, MAC and flash size.
#
# Usage:
#   .\detect_esp.ps1                  # probe likely ESP ports only
#   .\detect_esp.ps1 -All             # probe every COM port
#   .\detect_esp.ps1 -Port COM15      # probe one (or more) specific ports
#   .\detect_esp.ps1 -All -Json       # machine-readable output
#   .\detect_esp.ps1 -TimeoutSec 20   # per-port connect timeout
#
# Exit code: 0 = at least one ESP found, 1 = none found, 2 = setup error.

[CmdletBinding()]
param(
    [string[]]$Port,
    [switch]$All,
    [int]$TimeoutSec = 15,
    [switch]$Json
)

$ErrorActionPreference = "Stop"

# ---------------------------------------------------------------- toolchain --
# ESP-IDF install used by this repo (see AGETNS.md)
$IdfPath   = "C:\esp\v6.1.1\esp-idf"
$ToolsPath = "C:\Espressif\tools"

function Resolve-Python {
    $candidates = @()
    if ($env:IDF_PYTHON_ENV_PATH) {
        $candidates += (Join-Path $env:IDF_PYTHON_ENV_PATH "Scripts\python.exe")
    }
    $candidates += "C:\Espressif\tools\python\v6.1.1\venv\Scripts\python.exe"
    if (Get-Command python -ErrorAction SilentlyContinue) {
        $candidates += (Get-Command python).Source
    }
    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath $c)) { return $c }
    }
    return $null
}

$Python = Resolve-Python
if (-not $Python) {
    Write-Host "ERROR: no Python found. Set IDF_PYTHON_ENV_PATH or install ESP-IDF." -ForegroundColor Red
    exit 2
}

# esptool v5 is shipped as a module inside the IDF venv
& $Python -m esptool version *> $null
if ($LASTEXITCODE -ne 0) {
    Write-Host "ERROR: esptool not importable by $Python" -ForegroundColor Red
    Write-Host "       Check the IDF venv, or run: $Python -m pip install esptool" -ForegroundColor DarkGray
    exit 2
}

# ------------------------------------------------------------ port inventory --
# USB VIDs that ship on ESP development boards, mapped to a human label.
$KnownVid = @{
    "303A" = "Espressif USB-Serial/JTAG"   # native USB on C3/C6/S3/H2 ...
    "10C4" = "SiLabs CP210x"               # CP2102 / CP2104
    "1A86" = "WCH CH34x/CH91xx"            # CH340 / CH343 / CH9102
    "0403" = "FTDI FT232"
    "067B" = "Prolific PL2303"
}

function Get-SerialPorts {
    $list = @()
    $pnp = Get-CimInstance -ClassName Win32_PnPEntity -ErrorAction SilentlyContinue |
           Where-Object { $_.Name -match '\((COM\d+)\)' }

    foreach ($d in $pnp) {
        $devId = [string]$d.DeviceID
        $m = [regex]::Match($d.Name, '\((COM\d+)\)')
        if (-not $m.Success) { continue }
        $com = $m.Groups[1].Value

        $vid = $null; $pid_ = $null; $label = "unknown"
        $v = [regex]::Match($devId, 'VID_([0-9A-Fa-f]{4})')
        $p = [regex]::Match($devId, 'PID_([0-9A-Fa-f]{4})')
        if ($v.Success) {
            $vid = $v.Groups[1].Value.ToUpper()
            if ($p.Success) { $pid_ = $p.Groups[1].Value.ToUpper() }
            if ($KnownVid.ContainsKey($vid)) { $label = $KnownVid[$vid] }
            else { $label = "other USB ($vid`:$pid_)" }
        }

        $list += [pscustomobject]@{
            Port        = $com
            FriendlyName = ($d.Name -replace '\s*\(COM\d+\)\s*$', '')
            Vid         = $vid
            Pid         = $pid_
            Bridge      = $label
            LikelyEsp   = [bool]($vid -and $KnownVid.ContainsKey($vid))
        }
    }
    return $list
}

$available = Get-SerialPorts

# ------------------------------------------------------------ port selection --
$targets = @()
if ($Port) {
    foreach ($p in $Port) {
        $norm = $p.ToUpper()
        if ($norm -notmatch '^COM\d+$') { $norm = "COM$($norm -replace '^COM', '')" }
        $meta = $available | Where-Object { $_.Port -eq $norm } | Select-Object -First 1
        if (-not $meta) {
            # declared but not in WMI (e.g. virtual port) — still worth probing
            $meta = [pscustomobject]@{
                Port = $norm; FriendlyName = "(not enumerated)"; Vid = $null; Pid = $null
                Bridge = "unknown"; LikelyEsp = $false
            }
        }
        $targets += $meta
    }
}
elseif ($All) {
    $targets = @($available)
}
else {
    $targets = @($available | Where-Object { $_.LikelyEsp })
    if ($targets.Count -eq 0 -and $available.Count -gt 0) {
        Write-Host "No port with a known ESP USB bridge found; probing all $($available.Count) ports." -ForegroundColor DarkYellow
        $targets = @($available)
    }
}

if ($targets.Count -eq 0) {
    Write-Host "No COM port found at all. Connect the board with a data cable." -ForegroundColor Yellow
    exit 1
}

# ------------------------------------------------------------------- probing --
function Invoke-EsptoolFlashId {
    param(
        [string]$PythonExe,
        [string]$ComPort,
        [int]$Timeout
    )

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $PythonExe
    # NOTE: ProcessStartInfo.ArgumentList is .NET Core only; Windows PowerShell
    # 5.1 needs the single command-line string below.
    $psi.Arguments = '-m esptool --port "{0}" --baud 115200 --before default-reset --after hard-reset flash-id' -f $ComPort
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError  = $true
    $psi.UseShellExecute        = $false
    $psi.CreateNoWindow         = $true

    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
    }
    catch {
        return [pscustomobject]@{ Text = "launch failed: $($_.Exception.Message)"; ExitCode = -1; TimedOut = $false }
    }
    $outTask = $proc.StandardOutput.ReadToEndAsync()
    $errTask = $proc.StandardError.ReadToEndAsync()

    $finished = $proc.WaitForExit($Timeout * 1000)
    if (-not $finished) {
        # Kill(bool) exists on .NET Core only; fall back for .NET Framework.
        try { $proc.Kill($true) } catch { try { $proc.Kill() } catch { } }
        [void]$proc.WaitForExit(3000)
        return [pscustomobject]@{ Text = ""; ExitCode = -1; TimedOut = $true }
    }

    $text = ""
    try { $text = $outTask.GetAwaiter().GetResult() } catch { }
    try { $text += $errTask.GetAwaiter().GetResult() } catch { }
    return [pscustomobject]@{ Text = $text; ExitCode = $proc.ExitCode; TimedOut = $false }
}

function Parse-FlashId {
    param([string]$Text)

    $r = [ordered]@{
        Chip = $null; Package = $null; Revision = $null; Features = $null
        Mac = $null; Crystal = $null; UsbMode = $null; FlashSize = $null
        FlashVendor = $null; Status = $null; Error = $null
    }

    # "Chip type:          ESP32-C3 (QFN32) (revision v0.4)"
    $m = [regex]::Match($Text, 'Chip type:\s*([^\r\n]+)')
    if ($m.Success) {
        $raw = $m.Groups[1].Value.Trim()
        $c = [regex]::Match($raw, '^(ESP[0-9A-Za-z\-]+)')
        if ($c.Success) { $r.Chip = $c.Groups[1].Value }
        $pk = [regex]::Match($raw, '\((QFN\d+|ESP\d+-[^)]+)\)')
        if ($pk.Success) { $r.Package = $pk.Groups[1].Value }
        $rv = [regex]::Match($raw, 'revision\s+(v[\w.]+)')
        if ($rv.Success) { $r.Revision = $rv.Groups[1].Value }
    }
    # fallback for older/newer esptool wording
    if (-not $r.Chip) {
        $m = [regex]::Match($Text, 'Detecting chip type\.\.\.\s*(ESP[\w\-]+)')
        if ($m.Success) { $r.Chip = $m.Groups[1].Value }
    }

    $m = [regex]::Match($Text, 'Features:\s*([^\r\n]+)')
    if ($m.Success) { $r.Features = $m.Groups[1].Value.Trim() }

    $m = [regex]::Match($Text, 'Crystal frequency:\s*([^\r\n]+)')
    if ($m.Success) { $r.Crystal = $m.Groups[1].Value.Trim() }

    $m = [regex]::Match($Text, 'USB mode:\s*([^\r\n]+)')
    if ($m.Success) { $r.UsbMode = $m.Groups[1].Value.Trim() }

    $m = [regex]::Match($Text, 'MAC:\s*([0-9A-Fa-f]{2}(?::[0-9A-Fa-f]{2}){5})')
    if ($m.Success) { $r.Mac = $m.Groups[1].Value.ToUpper() }

    $m = [regex]::Match($Text, 'Detected flash size:\s*([^\r\n]+)')
    if ($m.Success) { $r.FlashSize = $m.Groups[1].Value.Trim() }

    $m = [regex]::Match($Text, 'Manufacturer:\s*(\w+)')
    if ($m.Success) { $r.FlashVendor = $m.Groups[1].Value.Trim() }

    return $r
}

function Classify-Failure {
    param([string]$Text, [bool]$TimedOut)

    if ($TimedOut) {
        return @{ Kind = "timeout"; Error = "timeout: no bootloader response" }
    }
    if ($Text -match 'could not open port|Access is denied|PermissionError|拒绝访问|busy') {
        return @{ Kind = "busy"; Error = "port busy (close the serial monitor / idf.py monitor and retry)" }
    }
    if ($Text -match 'No serial port|Invalid port|FileNotFoundError') {
        return @{ Kind = "gone"; Error = "port disappeared" }
    }
    if ($Text -match 'Failed to connect|no serial data received|Wrong boot mode') {
        return @{ Kind = "no-response"; Error = "no ESP response (not an ESP, or board not in download mode)" }
    }
    return @{ Kind = "no-response"; Error = "no ESP response" }
}

$results = @()
$present = @()
try { $present = [System.IO.Ports.SerialPort]::GetPortNames() } catch { }
$idx = 0
foreach ($t in $targets) {
    $idx++
    $com = $t.Port

    # A port that does not exist cannot be probed; report it instead of
    # letting esptool fail with an ambiguous "could not open port" error.
    if ($present.Count -gt 0 -and $present -notcontains $com) {
        if (-not $Json) {
            Write-Host ("[{0}/{1}] {2} ... not present" -f $idx, $targets.Count, $com) -ForegroundColor DarkGray
        }
        $results += [pscustomobject]@{
            Port = $com; Chip = $null; Package = $null; Revision = $null; Mac = $null
            FlashSize = $null; UsbMode = $null; Crystal = $null; Features = $null
            Bridge = $t.Bridge; FriendlyName = $t.FriendlyName
            Status = "absent"; Error = "port not present on this machine"
        }
        continue
    }

    if (-not $Json) {
        Write-Host ("[{0}/{1}] probing {2}  ({3}) ..." -f $idx, $targets.Count, $com, $t.Bridge) -NoNewline
    }

    try {
        $run = Invoke-EsptoolFlashId -PythonExe $Python -ComPort $com -Timeout $TimeoutSec
    }
    catch {
        $run = [pscustomobject]@{ Text = "probe error: $($_.Exception.Message)"; ExitCode = -1; TimedOut = $false }
    }
    $parsed = Parse-FlashId -Text $run.Text

    if ($parsed.Chip -and $run.ExitCode -eq 0) {
        $parsed.Status = "OK"
    }
    else {
        $fail = Classify-Failure -Text $run.Text -TimedOut $run.TimedOut
        $parsed.Error  = $fail.Error
        switch ($fail.Kind) {
            "busy"        { $parsed.Status = "busy" }
            "gone"        { $parsed.Status = "gone" }
            "timeout"     { $parsed.Status = "no-response" }
            default       { $parsed.Status = "no-response" }
        }
        if ($parsed.Chip) { $parsed.Status = "partial" }   # chip type seen but command failed afterwards
    }

    if (-not $Json) {
        switch ($parsed.Status) {
            "OK"          { Write-Host " ESP found" -ForegroundColor Green }
            "partial"     { Write-Host " ESP (incomplete read)" -ForegroundColor Yellow }
            "busy"        { Write-Host (" {0}" -f $parsed.Error) -ForegroundColor Yellow }
            default       { Write-Host (" {0}" -f $parsed.Error) -ForegroundColor DarkGray }
        }
    }

    $results += [pscustomobject]@{
        Port       = $com
        Chip       = $parsed.Chip
        Package    = $parsed.Package
        Revision   = $parsed.Revision
        Mac        = $parsed.Mac
        FlashSize  = $parsed.FlashSize
        UsbMode    = $parsed.UsbMode
        Crystal    = $parsed.Crystal
        Features   = $parsed.Features
        Bridge     = $t.Bridge
        FriendlyName = $t.FriendlyName
        Status     = $parsed.Status
        Error      = $parsed.Error
    }
}

$found = @($results | Where-Object { $_.Status -in @("OK", "partial") })

if ($Json) {
    $payload = [pscustomobject]@{
        Python   = $Python
        Scanned  = $targets.Count
        Found    = $found.Count
        Devices  = $results
    }
    $payload | ConvertTo-Json -Depth 5
}
else {
    Write-Host ""
    if ($found.Count -gt 0) {
        Write-Host ("Detected {0} ESP device(s):" -f $found.Count) -ForegroundColor Green
        $found |
            Select-Object Port, Chip, Revision, Mac, FlashSize, UsbMode, Bridge |
            Format-Table -AutoSize | Out-String | Write-Host

        foreach ($d in $found) {
            $rev = if ($d.Revision) { " $($d.Revision)" } else { "" }
            $mem = if ($d.FlashSize) { ", $($d.FlashSize) flash" } else { "" }
            Write-Host (">>> {0}: {1}{2}{3}" -f $d.Port, $d.Chip, $rev, $mem) -ForegroundColor Cyan
        }

        if ($found.Count -eq 1) {
            $p = $found[0].Port
            Write-Host ""
            Write-Host "Next steps:" -ForegroundColor DarkGray
            Write-Host ("  idf.py -p {0} flash monitor" -f $p) -ForegroundColor DarkGray
            Write-Host ("  .\blink\flash.ps1 {0}" -f $p) -ForegroundColor DarkGray
        }
        else {
            Write-Host ""
            Write-Host "Multiple boards online - pick a port explicitly, e.g. -Port $($found[0].Port)" -ForegroundColor DarkGray
        }
    }
    else {
        Write-Host "No ESP device answered on the probed port(s)." -ForegroundColor Yellow
        Write-Host "Tips: use a data cable, hold BOOT while plugging in if auto-reset fails," -ForegroundColor DarkGray
        Write-Host "      and close any serial monitor that owns the port." -ForegroundColor DarkGray
    }

    $silent = @($results | Where-Object { $_.Status -in @("no-response", "gone", "absent") })
    $busy   = @($results | Where-Object { $_.Status -eq "busy" })

    if ($silent.Count -gt 0) {
        Write-Host ""
        Write-Host "Not ESP:" -ForegroundColor DarkGray
        $silent | Select-Object Port, Bridge, Error | Format-Table -AutoSize | Out-String | Write-Host
    }
    if ($busy.Count -gt 0) {
        Write-Host ""
        Write-Host "Skipped (port in use, unknown device):" -ForegroundColor DarkGray
        $busy | Select-Object Port, Bridge, Error | Format-Table -AutoSize | Out-String | Write-Host
    }
}

if ($found.Count -gt 0) { exit 0 } else { exit 1 }
