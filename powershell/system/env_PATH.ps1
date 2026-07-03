<#
.SYNOPSIS
    Export or import PATH environment variable entries.

.DESCRIPTION
    /export [[-Path] <string>]
        Merge System PATH + User PATH, de-duplicate, sort alphabetically,
        and save to file. Default: %USERPROFILE%\bak\PATH.txt (one path per line, UTF-8).
        Use custom path to specify alternate location.

    /import
        1. First back up the current System + User PATH (merged, de-duped) to
           %USERPROFILE%\bak\PATH_bak.txt.
        2. Read %USERPROFILE%\bak\PATH.txt and d:\conf\PATH.txt (skip if not exist),
           and add each entry to the User PATH, skipping any path that:
             - is already present in the current PATH_bak (sys or user), or
             - does not exist on disk.

    /clean
        Check both System and User PATH for non-existent directories.
        Print and remove any paths that do not exist on disk.

.EXAMPLE
    .\env_PATH.ps1 # show help
#>

param(
    [Parameter(Position = 0)]
    [ValidateSet('/export', '/import', '/clean', '')]
    [string]$Action = '',

    [Parameter(Position = 1)]
    [string]$Path
)

$bakDir     = Join-Path $env:USERPROFILE 'bak'
$exportFile = if ($Path) { $Path } else { Join-Path $bakDir 'PATH.txt' }
$backupFile = Join-Path $bakDir 'PATH_bak.txt'
$confFile   = 'd:\conf\PATH.txt'

# ── helper: ensure bak dir exists ─────────────────────────────────────────────
function Ensure-BakDir {
    if (-not (Test-Path $bakDir)) {
        New-Item -ItemType Directory -Path $bakDir | Out-Null
        Write-Host "Created backup directory: $bakDir"
    }
}

# ── helper: read sys + user PATH, merge, de-dup, sort ─────────────────────────
function Get-MergedPath {
    $sys  = [System.Environment]::GetEnvironmentVariable('PATH', 'Machine') -split ';'
    $user = [System.Environment]::GetEnvironmentVariable('PATH', 'User')    -split ';'
    return ($sys + $user) |
           Where-Object { $_ -ne '' } |
           Sort-Object -Unique   # case-insensitive unique + sort
}

# ─── no action → show usage ───────────────────────────────────────────────────
if (-not $Action) {
    $examples = @(
        '.\env_PATH.ps1 /export # %USERPROFILE%\bak\PATH.txt',
        '.\env_PATH.ps1 /export d:\conf\PATH.txt',
        '.\env_PATH.ps1 /import # import both files above',
        '.\env_PATH.ps1 /clean  # remove non-existent paths from PATH'
    )
    Write-Host "Usage:" -ForegroundColor Cyan
    $examples | ForEach-Object { Write-Host "    $_" }
    exit
}

# ─── /export ──────────────────────────────────────────────────────────────────
if ($Action -eq '/export') {

    $paths = Get-MergedPath

    Ensure-BakDir
    $paths | Set-Content -Path $exportFile -Encoding UTF8
    Write-Host "Exported $($paths.Count) path(s) to: $exportFile"
}

# ─── /import ──────────────────────────────────────────────────────────────────
elseif ($Action -eq '/import') {

    # Check if at least one import source exists
    if (-not (Test-Path $exportFile) -and -not (Test-Path $confFile)) {
        Write-Error "No import file found. Checked: $exportFile, $confFile"
        exit 1
    }

    Ensure-BakDir

    # Step 1 — back up current merged PATH to PATH_bak.txt
    $currentMerged = Get-MergedPath
    $currentMerged | Set-Content -Path $backupFile -Encoding UTF8
    Write-Host "Backed up current PATH ($($currentMerged.Count) entries) to: $backupFile"

    # Step 2 — read import list from both sources (skip if not exist)
    $importPaths = [System.Collections.Generic.List[string]]::new()

    if (Test-Path $exportFile) {
        Write-Host "Reading from: $exportFile"
        Get-Content -Path $exportFile -Encoding UTF8 | Where-Object { $_ -ne '' } | ForEach-Object { [void]$importPaths.Add($_) }
    } else {
        Write-Host "[SKIP] Not found: $exportFile"
    }

    if (Test-Path $confFile) {
        Write-Host "Reading from: $confFile"
        Get-Content -Path $confFile -Encoding UTF8 | Where-Object { $_ -ne '' } | ForEach-Object { [void]$importPaths.Add($_) }
    } else {
        Write-Host "[SKIP] Not found: $confFile"
    }

    # De-duplicate after merging
    $importPaths = $importPaths | Select-Object -Unique

    # Build a fast lookup set from PATH_bak (case-insensitive)
    $bakSet = [System.Collections.Generic.HashSet[string]]::new(
                  [System.StringComparer]::OrdinalIgnoreCase)
    $currentMerged | ForEach-Object { [void]$bakSet.Add($_) }

    # Current User PATH (for appending)
    $userRaw   = [System.Environment]::GetEnvironmentVariable('PATH', 'User')
    $userPaths = $userRaw -split ';' | Where-Object { $_ -ne '' }

    $added = [System.Collections.Generic.List[string]]::new()

    foreach ($p in $importPaths) {

        # Skip if already in current sys/user PATH
        if ($bakSet.Contains($p)) {
            Write-Host "[SKIP] Already in PATH: $p"
            continue
        }

        # Skip if directory does not exist on disk
        if (-not (Test-Path -LiteralPath $p)) {
            Write-Host "[SKIP] Path not found on disk: $p"
            continue
        }

        $added.Add($p)
    }

    if ($added.Count -gt 0) {
        $newUserPath = ($userPaths + $added) -join ';'
        [System.Environment]::SetEnvironmentVariable('PATH', $newUserPath, 'User')
        Write-Host "`nAdded $($added.Count) new path(s) to User PATH:"
        $added | ForEach-Object { Write-Host "  [+] $_" }
    } else {
        Write-Host "`nNothing to import — all paths were skipped."
    }
}

# ─── /clean ──────────────────────────────────────────────────────────────────
elseif ($Action -eq '/clean') {

    Ensure-BakDir

    # Back up current merged PATH
    $currentMerged = Get-MergedPath
    $currentMerged | Set-Content -Path $backupFile -Encoding UTF8
    Write-Host "Backed up current PATH ($($currentMerged.Count) entries) to: $backupFile"

    $sysPaths  = [System.Environment]::GetEnvironmentVariable('PATH', 'Machine') -split ';' | Where-Object { $_ -ne '' }
    $userPaths = [System.Environment]::GetEnvironmentVariable('PATH', 'User')    -split ';' | Where-Object { $_ -ne '' }

    $removedSys  = [System.Collections.Generic.List[string]]::new()
    $removedUser = [System.Collections.Generic.List[string]]::new()
    $validSys    = [System.Collections.Generic.List[string]]::new()
    $validUser   = [System.Collections.Generic.List[string]]::new()

    # Check System PATH
    foreach ($p in $sysPaths) {
        if (Test-Path -LiteralPath $p) {
            [void]$validSys.Add($p)
        } else {
            [void]$removedSys.Add($p)
            Write-Host "  [REMOVE-SYS] $p" -ForegroundColor Yellow
        }
    }

    # Check User PATH
    foreach ($p in $userPaths) {
        if (Test-Path -LiteralPath $p) {
            [void]$validUser.Add($p)
        } else {
            [void]$removedUser.Add($p)
            Write-Host "  [REMOVE-USER] $p" -ForegroundColor Yellow
        }
    }

    # Update environment if anything was removed
    if ($removedSys.Count -gt 0) {
        $newSysPath = $validSys -join ';'
        [System.Environment]::SetEnvironmentVariable('PATH', $newSysPath, 'Machine')
    }

    if ($removedUser.Count -gt 0) {
        $newUserPath = $validUser -join ';'
        [System.Environment]::SetEnvironmentVariable('PATH', $newUserPath, 'User')
    }

    $totalRemoved = $removedSys.Count + $removedUser.Count
    if ($totalRemoved -gt 0) {
        Write-Host "`nRemoved $totalRemoved non-existent path(s) from PATH:"
        Write-Host "  System: $($removedSys.Count), User: $($removedUser.Count)"
        Write-Host "`nNOTE: Restart your shell for changes to take effect."
    } else {
        Write-Host "`nAll paths in PATH exist on disk. Nothing to clean."
    }
}
