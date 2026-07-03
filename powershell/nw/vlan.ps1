#requires -RunAsAdministrator

Get-NetAdapterAdvancedProperty | Where-Object {$_.DisplayName -like "*VLAN*"}

. $PSScriptRoot\..\Lib.ps1

# ─────────────────────────────────────────────
#  Get Adapters (exclude Bluetooth)
# ─────────────────────────────────────────────

Write-Step 'Getting Network Adapters'

$adapters = @(Get-NetAdapter | Where-Object {
    $_.InterfaceDescription -notmatch 'Bluetooth|Hyper-V|VMware'
})

if ($adapters.Count -eq 0) {
    Write-Warn 'No usable network adapter found.'
    exit 1
}

Write-Host ''
for ($i = 0; $i -lt $adapters.Count; $i++) {
    $a = $adapters[$i]
    Write-Host "[$($i + 1)] $($a.Name)  ($($a.InterfaceDescription))  [Status: $($a.Status)]"
}

if ($adapters.Count -eq 1) {
    Write-Host "`nOnly one NIC found, auto-selecting it."
    $index = 0
} else {
    $selection = Read-Host -Prompt "`nSelect a NIC [1..$($adapters.Count)]"
    $index = [int]$selection - 1

    if ($index -lt 0 -or $index -ge $adapters.Count) {
        Write-Warn "Invalid selection: $selection"
        exit 1
    }
}

$selectedNic = $adapters[$index]
Write-Info "Selected NIC: $($selectedNic.Name)"

# ─────────────────────────────────────────────
#  VLAN ID
# ─────────────────────────────────────────────

Write-Step 'VLAN Configuration'

$vlanId = Read-Host -Prompt 'Enter VLAN ID (1-4094)'
$vlanId = [int]$vlanId

if ($vlanId -lt 1 -or $vlanId -gt 4094) {
    Write-Warn "Invalid VLAN ID: $vlanId (must be 1-4094)"
    exit 1
}

# ─────────────────────────────────────────────
#  Apply VLAN
# ─────────────────────────────────────────────

Write-Step 'Applying VLAN'

$nicName = $selectedNic.Name

# Different NIC drivers use different property names for VLAN ID
$vlanPropNames = @(
    'VLAN ID',
    'Virtual LAN ID',
    'VLAN & Priority',
    'Packet Priority & VLAN'
)

$vlanProp = $null
foreach ($propName in $vlanPropNames) {
    $vlanProp = Get-NetAdapterAdvancedProperty -Name $nicName -DisplayName $propName -ErrorAction SilentlyContinue
    if ($vlanProp) { break }
}

if (-not $vlanProp) {
    Write-Warn "VLAN advanced property not found on adapter '$nicName'. Supported property names: $($vlanPropNames -join ', ')"
    Write-Tip 'Available advanced properties on this adapter:'
    Get-NetAdapterAdvancedProperty -Name $nicName | Select-Object DisplayName, DisplayValue
    exit 1
}

Write-Info "Found VLAN property: '$($vlanProp.DisplayName)' (current: $($vlanProp.DisplayValue))"

$regDisplayName = $vlanProp.RegistryKeyword

Invoke-Steps { Set-NetAdapterAdvancedProperty -Name $nicName -RegistryKeyword $regDisplayName -RegistryValue $vlanId }

Write-Info "VLAN $vlanId has been set on adapter '$nicName'"

# Verify
$vlanQuery = Get-NetAdapterAdvancedProperty -Name $nicName -RegistryKeyword $regDisplayName -ErrorAction SilentlyContinue
if ($vlanQuery) {
    Write-Host "Current VLAN ID: $($vlanQuery.DisplayValue)"
}
