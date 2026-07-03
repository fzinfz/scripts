#Requires -Version 5.1
<#
.SYNOPSIS
    Backup or restore desktop shortcuts via TOML.
.DESCRIPTION
    /export : Backup desktop shortcuts to %USERPROFILE%\bak\desktop_shortcuts.toml
    /import : Restore shortcuts from TOML. Skips if the target path does not exist
              or the destination .lnk already exists.
.EXAMPLE
    .\desktop_shortcuts.ps1 /export
    .\desktop_shortcuts.ps1 /import
#>

$ErrorActionPreference = 'Stop'

# --- manual arg parsing (supports /export and /import) ---
$DoExport = $false
$DoImport = $false
foreach ($arg in $args) {
    switch -Regex ($arg.ToLower()) {
        '^/(export|e)$'  { $DoExport = $true }
        '^/(import|i)$'  { $DoImport = $true }
    }
}
if (-not $DoExport -and -not $DoImport) {
    $DoExport = $true
}

# --- paths ---
$DesktopDir  = Join-Path $env:USERPROFILE 'Desktop'
$BackupDir   = Join-Path $env:USERPROFILE 'bak'
$TomlFile    = Join-Path $BackupDir 'desktop_shortcuts.toml'

# --- helper: escape TOML string ---
function Escape-TomlString([string]$s) {
    if ([string]::IsNullOrEmpty($s)) { return '""' }
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.Append('"')
    foreach ($c in $s.ToCharArray()) {
        switch ($c) {
            '"' { [void]$sb.Append('\"'); break }
            '\' { [void]$sb.Append('\\'); break }
            "`b" { [void]$sb.Append('\b'); break }
            "`t" { [void]$sb.Append('\t'); break }
            "`n" { [void]$sb.Append('\n'); break }
            "`r" { [void]$sb.Append('\r'); break }
            default { [void]$sb.Append($c) }
        }
    }
    [void]$sb.Append('"')
    return $sb.ToString()
}

# --- helper: unescape TOML string ---
function Unescape-TomlString([string]$s) {
    $s = $s.Trim()
    if ($s.Length -ge 2 -and $s[0] -eq '"' -and $s[$s.Length - 1] -eq '"') {
        $s = $s.Substring(1, $s.Length - 2)
    }
    $sb = [System.Text.StringBuilder]::new()
    $esc = $false
    foreach ($c in $s.ToCharArray()) {
        if ($esc) {
            switch ($c) {
                '"' { [void]$sb.Append('"'); break }
                '\' { [void]$sb.Append('\'); break }
                'b'  { [void]$sb.Append("`b"); break }
                't'  { [void]$sb.Append("`t"); break }
                'n'  { [void]$sb.Append("`n"); break }
                'r'  { [void]$sb.Append("`r"); break }
                default { [void]$sb.Append($c) }
            }
            $esc = $false
        } elseif ($c -eq '\') {
            $esc = $true
        } else {
            [void]$sb.Append($c)
        }
    }
    return $sb.ToString()
}

# --- helper: parse TOML shortcuts ---
function Parse-TomlShortcuts([string]$FilePath) {
    $lines = Get-Content -Path $FilePath -Encoding UTF8
    $shortcuts = @()
    $current = $null

    foreach ($raw in $lines) {
        $line = $raw.Trim()
        if ([string]::IsNullOrEmpty($line) -or $line.StartsWith('#')) { continue }

        if ($line -eq '[[shortcut]]') {
            if ($null -ne $current) { $shortcuts += $current }
            $current = @{}
            continue
        }

        if ($null -eq $current) { continue }

        $m = [regex]::Match($line, '^(\w+)\s*=\s*(.*)$')
        if ($m.Success) {
            $key   = $m.Groups[1].Value
            $value = $m.Groups[2].Value.Trim()
            $current[$key] = $value
        }
    }
    if ($null -ne $current) { $shortcuts += $current }
    return $shortcuts
}

# --- helper: test whether shortcut target exists ---
function Test-ShortcutTargetValid([string]$Target) {
    if ([string]::IsNullOrEmpty($Target)) { return $false }
    # URLs are always considered valid
    if ($Target -match '^[a-zA-Z][a-zA-Z0-9+.-]*://') { return $true }
    return Test-Path -LiteralPath $Target
}

# ======================== EXPORT ========================
if ($DoExport) {
    if (-not (Test-Path $BackupDir -PathType Container)) {
        New-Item -ItemType Directory -Path $BackupDir -Force | Out-Null
    }

    $Shortcuts = Get-ChildItem -Path $DesktopDir -Filter '*.lnk' -File | Sort-Object Name

    if (-not $Shortcuts) {
        Write-Host "No .lnk files found on Desktop." -ForegroundColor Yellow
        Set-Content -Path $TomlFile -Value "# No desktop shortcuts found.`n" -Encoding UTF8
        return
    }

    $Toml = [System.Text.StringBuilder]::new()
    [void]$Toml.AppendLine("# Desktop shortcuts backup")
    [void]$Toml.AppendLine("# Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
    [void]$Toml.AppendLine("# Source: $DesktopDir")
    [void]$Toml.AppendLine()

    $Shell  = New-Object -ComObject WScript.Shell
    $Index  = 0

    foreach ($File in $Shortcuts) {
        try {
            $Lnk = $Shell.CreateShortcut($File.FullName)
        } catch {
            Write-Warning "Failed to read shortcut: $($File.Name) — $_"
            continue
        }

        $Index++
        [void]$Toml.AppendLine("[[shortcut]]")
        [void]$Toml.AppendLine("index = $Index")
        [void]$Toml.AppendLine("name = $(Escape-TomlString $File.BaseName)")
        [void]$Toml.AppendLine("source_lnk = $(Escape-TomlString $File.FullName)")
        [void]$Toml.AppendLine("target = $(Escape-TomlString $Lnk.TargetPath)")
        [void]$Toml.AppendLine("arguments = $(Escape-TomlString $Lnk.Arguments)")
        [void]$Toml.AppendLine("working_dir = $(Escape-TomlString $Lnk.WorkingDirectory)")
        [void]$Toml.AppendLine("icon_location = $(Escape-TomlString $Lnk.IconLocation)")
        [void]$Toml.AppendLine("window_style = $($Lnk.WindowStyle)")
        [void]$Toml.AppendLine("hotkey = $(Escape-TomlString $Lnk.Hotkey)")
        [void]$Toml.AppendLine()

        [System.Runtime.InteropServices.Marshal]::ReleaseComObject($Lnk) | Out-Null
    }

    [System.Runtime.InteropServices.Marshal]::ReleaseComObject($Shell) | Out-Null

    Set-Content -Path $TomlFile -Value $Toml.ToString().TrimEnd() -Encoding UTF8 -NoNewline
    Write-Host "Backed up $Index shortcut(s) to:" -ForegroundColor Green
    Write-Host "  $TomlFile" -ForegroundColor Cyan
    return
}

# ======================== IMPORT ========================
if ($DoImport) {
    if (-not (Test-Path $TomlFile -PathType Leaf)) {
        Write-Error "TOML file not found: $TomlFile"
        return
    }

    $Shortcuts = Parse-TomlShortcuts -FilePath $TomlFile
    if (-not $Shortcuts) {
        Write-Host "No shortcuts found in TOML file." -ForegroundColor Yellow
        return
    }

    $Shell  = New-Object -ComObject WScript.Shell
    $Done   = 0
    $SkipExist = 0
    $SkipMissing = 0

    foreach ($Item in $Shortcuts) {
        $Name        = Unescape-TomlString $Item['name']
        $SourceLnk   = Unescape-TomlString $Item['source_lnk']
        $Target      = Unescape-TomlString $Item['target']
        $Arguments   = Unescape-TomlString $Item['arguments']
        $WorkingDir  = Unescape-TomlString $Item['working_dir']
        $IconLoc     = Unescape-TomlString $Item['icon_location']
        $WindowStyle = if ($Item.ContainsKey('window_style')) { [int]$Item['window_style'] } else { 1 }
        $Hotkey      = Unescape-TomlString $Item['hotkey']

        # decide output path
        if (-not [string]::IsNullOrEmpty($SourceLnk)) {
            $OutPath = $SourceLnk
        } else {
            $OutPath = Join-Path $DesktopDir "$Name.lnk"
        }

        # skip if already exists
        if (Test-Path -LiteralPath $OutPath) {
            Write-Host "[SKIP EXIST] $OutPath" -ForegroundColor DarkGray
            $SkipExist++
            continue
        }

        # skip if target path does not exist (allow URLs)
        if (-not (Test-ShortcutTargetValid $Target)) {
            Write-Host "[SKIP MISSING] target not found: $Target" -ForegroundColor DarkYellow
            $SkipMissing++
            continue
        }

        try {
            $Lnk = $Shell.CreateShortcut($OutPath)
            $Lnk.TargetPath       = $Target
            $Lnk.Arguments        = $Arguments
            $Lnk.WorkingDirectory = $WorkingDir
            $Lnk.IconLocation     = $IconLoc
            $Lnk.WindowStyle      = $WindowStyle
            if (-not [string]::IsNullOrEmpty($Hotkey)) {
                $Lnk.Hotkey = $Hotkey
            }
            $Lnk.Save()
            Write-Host "[CREATED] $OutPath" -ForegroundColor Green
            $Done++
        } catch {
            Write-Warning "Failed to create shortcut '$OutPath': $_"
        } finally {
            if ($Lnk) {
                [System.Runtime.InteropServices.Marshal]::ReleaseComObject($Lnk) | Out-Null
            }
        }
    }

    [System.Runtime.InteropServices.Marshal]::ReleaseComObject($Shell) | Out-Null

    Write-Host "`nImport complete: $Done created, $SkipExist skipped (exists), $SkipMissing skipped (missing target)." -ForegroundColor Cyan
    return
}
