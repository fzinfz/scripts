<#
.SYNOPSIS
    Renew the DHCP IP address of a selected network adapter
.DESCRIPTION
    Lists all network adapters, prompts the user to select one, then releases and
    renews its DHCP lease and shows the resulting IPv4 address.
.NOTES
    Requires administrator privileges
#>

#Requires -RunAsAdministrator

. $PSScriptRoot\..\Lib.ps1

# ─────────────────────────────────────────────
#  Get Adapters
# ─────────────────────────────────────────────

Write-Step 'Getting Network Adapters'

$exclude = 'TAP-Windows|Bluetooth|Tailscale'

$adapters = @(Get-NetAdapter | Where-Object {
    $_.Name -notmatch $exclude -and $_.InterfaceDescription -notmatch $exclude
} | Sort-Object Name)

if ($adapters.Count -eq 0) {
    Write-Warn 'No usable network adapter found.'
    exit 1
}

Write-Host ''
for ($i = 0; $i -lt $adapters.Count; $i++) {
    $a = $adapters[$i]
    $ip = (Get-NetIPAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Select-Object -ExpandProperty IPAddress) -join ', '
    if (-not $ip) { $ip = '-' }
    Write-Host "[$($i + 1)] $($a.Name)  ($($a.InterfaceDescription))  [Status: $($a.Status); IP: $ip]"
}

if ($adapters.Count -eq 1) {
    Write-Host "`nOnly one NIC found, auto-selecting it."
    $index = 0
}
else {
    $selection = Read-Host -Prompt "`nSelect a NIC [1..$($adapters.Count)]"
    $index = [int]$selection - 1

    if ($index -lt 0 -or $index -ge $adapters.Count) {
        Write-Warn "Invalid selection: $selection"
        exit 1
    }
}

$selectedNic = $adapters[$index]
$nicName = $selectedNic.Name
Write-Info "Selected NIC: $nicName"

# ─────────────────────────────────────────────
#  Renew IP
# ─────────────────────────────────────────────

$ipif = Get-NetIPInterface -InterfaceIndex $selectedNic.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Select-Object -First 1

if ($null -ne $ipif -and $ipif.Dhcp -eq 'Disabled') {
    Write-Warn "Adapter '$nicName' uses a static IPv4 address, DHCP renewal would have no effect."
    exit 1
}

Write-Step "Renewing IP Address on '$nicName'"

Invoke-Steps { ipconfig /release "$nicName" }
Invoke-Steps { ipconfig /renew "$nicName" }

# ─────────────────────────────────────────────
#  Verify
# ─────────────────────────────────────────────

Write-Step 'IPv4 Address After Renewal'
Invoke-Steps { Get-NetIPAddress -InterfaceAlias $nicName -AddressFamily IPv4 -ErrorAction SilentlyContinue | Select-Object IPAddress, PrefixLength | Format-Table -AutoSize }
