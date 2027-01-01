<#
.SYNOPSIS
    Find a process by name and kill it after confirmation
.DESCRIPTION
    - Prompts for a process name
    - Lists every matching <name>.exe process with its PID and full command line
    - Asks for confirmation
    - Kills the listed PID(s) if confirmed
#>

. $PSScriptRoot\..\Lib.ps1

# 1. Ask for process name -----------------------------------------------------
$rawName = Read-Host -Prompt 'Enter process name (e.g. notepad)'
Assert-Param $rawName 'process_name'

# Normalize to "<name>.exe"
$procName = $rawName.Trim()
if (-not $procName.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase)) {
    $procName = "$procName.exe"
}

# 2. List PID & full command line --------------------------------------------
Write-Step "Searching for $procName"
$processes = Get-CimInstance Win32_Process -Filter "Name = '$procName'"

if ($null -eq $processes -or $processes.Count -eq 0) {
    Write-Warn "No process named '$procName' is currently running."
    return
}

$processes |
    Select-Object ProcessId, Name, CommandLine |
    Format-Table -AutoSize -Wrap

# 3. Ask for confirmation -----------------------------------------------------
$confirm = Read-Host -Prompt "Kill all $($processes.Count) listed process(es)? [y/N]"
if ($confirm -notmatch '^(y|yes)$') {
    Write-Tip 'Aborted. No process was killed.'
    return
}

# 4. Kill --------------------------------------------------------------------
Write-Step "Killing $procName"
foreach ($p in $processes) {
    try {
        Stop-Process -Id $p.ProcessId -Force -ErrorAction Stop
        Write-Host -ForegroundColor Green "Killed PID $($p.ProcessId)"
    }
    catch {
        Write-Warn "Failed to kill PID $($p.ProcessId): $_"
    }
}
