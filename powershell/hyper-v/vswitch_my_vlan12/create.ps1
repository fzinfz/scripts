#requires -RunAsAdministrator
<#
.TODO
    seems not working
    
.SYNOPSIS
    Add a 2nd VLAN to a physical NIC using Hyper-V vSwitch.
.DESCRIPTION
    Creates an External Virtual Switch on a physical NIC, then adds management-OS
    virtual NICs (vNICs) each in access mode with its own VLAN ID.

    This allows multiple VLANs on a single physical NIC — something the driver-level
    approach (vlan.ps1) cannot do (one VLAN per adapter at the driver level).

    If a driver-level VLAN was previously set via vlan.ps1, this script will migrate it
    to the vSwitch-based approach.

    Prerequisites:
      - Hyper-V role enabled (or at least the Hyper-V PowerShell module)
      - Physical switch port configured as a trunk carrying all required VLAN IDs

#>

param(
    [string]$NicName,
    [int]$VlanId
)

. $PSScriptRoot\..\..\Lib.ps1

# ─────────────────────────────────────────────
#  Prerequisites
# ─────────────────────────────────────────────

Write-Step 'Checking Hyper-V Prerequisites'

if (-not (Get-Command New-VMSwitch -ErrorAction SilentlyContinue)) {
    Write-Warn 'Hyper-V module not found. Please enable Hyper-V first:'
    Write-Tip 'Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -All'
    exit 1
}

Write-Info 'Hyper-V module is available.'

# ─────────────────────────────────────────────
#  NIC Selection (exclude Bluetooth)
# ─────────────────────────────────────────────

Write-Step 'Getting Network Adapters'

$adapters = @(Get-NetAdapter | Where-Object {
    $_.InterfaceDescription -notmatch 'Bluetooth|Hyper-V|VMware'
})

if ($adapters.Count -eq 0) {
    Write-Warn 'No usable network adapter found.'
    exit 1
}

$selectedNic = $null

if ($NicName) {
    $selectedNic = $adapters | Where-Object { $_.Name -eq $NicName } | Select-Object -First 1
    if (-not $selectedNic) {
        Write-Warn "NIC '$NicName' not found. Available adapters:"
        $adapters | ForEach-Object { Write-Host "  - $($_.Name)" }
        exit 1
    }
    Write-Info "Auto-selected NIC: $($selectedNic.Name)"
} else {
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
}

$nicName    = $selectedNic.Name
$vSwitchName = "vSwitch-$nicName"

Write-Info "Selected NIC: $nicName"

# ─────────────────────────────────────────────
#  Check for Existing External vSwitch
# ─────────────────────────────────────────────

Write-Step 'Checking for Existing vSwitch'

$existingSwitch = Get-VMSwitch -ErrorAction SilentlyContinue | Where-Object {
    $_.SwitchType -eq 'External' -and
    $_.NetAdapterInterfaceDescription -eq $selectedNic.InterfaceDescription
}

if ($existingSwitch) {
    $vSwitchName = $existingSwitch.Name
    Write-Info "Found existing vSwitch: '$vSwitchName' on NIC '$nicName'"

    Write-Host ''
    Write-Host 'Current management vNICs and VLANs:'
    Get-VMNetworkAdapterVlan -ManagementOS -ErrorAction SilentlyContinue |
        Select-Object VMNetworkAdapterName, OperationMode, AccessVlanId, SwitchName |
        Format-Table -AutoSize

    # Check if management vNIC already has a VLAN
    $firstVlanId = 0
    $mgmtVlan = Get-VMNetworkAdapterVlan -ManagementOS -VMNetworkAdapterName $vSwitchName -ErrorAction SilentlyContinue
    if ($mgmtVlan -and $mgmtVlan.AccessVlanId -gt 0) {
        Write-Info "Management vNIC '$vSwitchName' already has VLAN $($mgmtVlan.AccessVlanId)"
        $firstVlanId = $mgmtVlan.AccessVlanId
    } else {
        Write-Info "Management vNIC '$vSwitchName' has no VLAN set."
        $firstVlanInput = Read-Host -Prompt 'Enter first VLAN ID for management vNIC (1-4094), or press Enter to skip'
        if ($firstVlanInput) {
            $firstVlanId = [int]$firstVlanInput
            if ($firstVlanId -lt 1 -or $firstVlanId -gt 4094) {
                Write-Warn "Invalid VLAN ID: $firstVlanId (must be 1-4094)"
                exit 1
            }
            Write-Step 'Applying First VLAN'
            Invoke-Steps { Set-VMNetworkAdapterVlan -ManagementOS -VMNetworkAdapterName $vSwitchName -Access -VlanId $firstVlanId }
            Write-Info "VLAN $firstVlanId set on management vNIC '$vSwitchName'"
        }
    }
} else {
    Write-Info "No vSwitch found on '$nicName'. Will create one."

    # ─────────────────────────────────────────
    #  Migrate Driver-Level VLAN (if present)
    # ─────────────────────────────────────────

    Write-Step 'Checking Driver-Level VLAN'

    $vlanPropNames = @(
        'VLAN ID',
        'Virtual LAN ID',
        'VLAN & Priority',
        'Packet Priority & VLAN'
    )

    $driverVlanProp = $null
    $driverVlanId   = 0

    foreach ($propName in $vlanPropNames) {
        $prop = Get-NetAdapterAdvancedProperty -Name $nicName -DisplayName $propName -ErrorAction SilentlyContinue
        if ($prop) {
            $driverVlanProp = $prop
            # Parse the numeric VLAN ID from the display value
            if ($prop.DisplayValue -match '(\d+)') {
                $driverVlanId = [int]$Matches[1]
            }
            break
        }
    }

    $firstVlanId = 0

    if ($driverVlanProp -and $driverVlanId -gt 0) {
        Write-Info "Found driver-level VLAN: $driverVlanId on adapter '$nicName'"
        Write-Warn "Creating a vSwitch will reset the driver-level VLAN."
        Write-Tip  "VLAN $driverVlanId will be re-applied on the management vNIC after vSwitch creation."

        $confirm = Read-Host -Prompt "`nProceed with vSwitch creation? (y/N)"
        if ($confirm -ne 'y' -and $confirm -ne 'Y') {
            Write-Warn 'Aborted by user.'
            exit 1
        }

        $firstVlanId = $driverVlanId

        # Clear driver-level VLAN (set to 0)
        $regKeyword = $driverVlanProp.RegistryKeyword
        Write-Info "Clearing driver-level VLAN..."
        Invoke-Steps { Set-NetAdapterAdvancedProperty -Name $nicName -RegistryKeyword $regKeyword -RegistryValue 0 }
    } else {
        Write-Info 'No driver-level VLAN found.'
    }

    # ─────────────────────────────────────────
    #  Create External vSwitch
    # ─────────────────────────────────────────

    Write-Step 'Creating External vSwitch'

    Write-Warn "This will briefly disrupt network connectivity on '$nicName' (~2-3 seconds)."
    $confirm = Read-Host -Prompt "`nProceed? (y/N)"
    if ($confirm -ne 'y' -and $confirm -ne 'Y') {
        Write-Warn 'Aborted by user.'
        exit 1
    }

    Invoke-Steps { New-VMSwitch -Name $vSwitchName -NetAdapterName $nicName -AllowManagementOS $true }
    Write-Info "vSwitch '$vSwitchName' created on NIC '$nicName'"

    # ─────────────────────────────────────────
    #  Set First VLAN on Management vNIC
    # ─────────────────────────────────────────

    if ($firstVlanId -eq 0) {
        Write-Step 'First VLAN Configuration (Management vNIC)'

        $firstVlanInput = Read-Host -Prompt 'Enter first VLAN ID for management vNIC (1-4094), or press Enter to skip'
        if ($firstVlanInput) {
            $firstVlanId = [int]$firstVlanInput
            if ($firstVlanId -lt 1 -or $firstVlanId -gt 4094) {
                Write-Warn "Invalid VLAN ID: $firstVlanId (must be 1-4094)"
                exit 1
            }
        }
    }

    if ($firstVlanId -ge 1 -and $firstVlanId -le 4094) {
        Write-Step 'Applying First VLAN'
        Invoke-Steps { Set-VMNetworkAdapterVlan -ManagementOS -VMNetworkAdapterName $vSwitchName -Access -VlanId $firstVlanId }
        Write-Info "VLAN $firstVlanId set on management vNIC '$vSwitchName'"
    } else {
        Write-Info 'Skipping first VLAN (management vNIC will be untagged).'
    }
}

# ─────────────────────────────────────────────
#  Add 2nd VLAN vNIC
# ─────────────────────────────────────────────

Write-Step 'Second VLAN Configuration'

if ($VlanId -gt 0) {
    $secondVlanId = $VlanId
    Write-Info "Using specified VLAN ID: $secondVlanId"
} else {
    $vlanInput = Read-Host -Prompt 'Enter second VLAN ID (1-4094)'
    if (-not $vlanInput) {
        Write-Warn 'No VLAN ID entered. Exiting.'
        exit 1
    }
    $secondVlanId = [int]$vlanInput
}

if ($secondVlanId -lt 1 -or $secondVlanId -gt 4094) {
    Write-Warn "Invalid VLAN ID: $secondVlanId (must be 1-4094)"
    exit 1
}

$vnicName = "VLAN-$secondVlanId"

# Check if vNIC already exists (idempotency)
$existingVnic = Get-VMNetworkAdapter -ManagementOS -Name $vnicName -ErrorAction SilentlyContinue
if ($existingVnic) {
    Write-Info "vNIC '$vnicName' already exists. Updating VLAN ID..."
    Invoke-Steps { Set-VMNetworkAdapterVlan -ManagementOS -VMNetworkAdapterName $vnicName -Access -VlanId $secondVlanId }
} else {
    Write-Info "Creating vNIC '$vnicName' with VLAN $secondVlanId..."
    Invoke-Steps { Add-VMNetworkAdapter -ManagementOS -Name $vnicName -SwitchName $vSwitchName }
    Invoke-Steps { Set-VMNetworkAdapterVlan -ManagementOS -VMNetworkAdapterName $vnicName -Access -VlanId $secondVlanId }
}

Write-Info "VLAN $secondVlanId set on vNIC '$vnicName'"

# ─────────────────────────────────────────────
#  Verify & Summary
# ─────────────────────────────────────────────

Write-Step 'Verification'

Write-Host ''
Write-Host 'Virtual Switch:'
Get-VMSwitch -Name $vSwitchName |
    Select-Object Name, SwitchType, NetAdapterInterfaceDescription |
    Format-Table -AutoSize

Write-Host 'Management vNICs and VLANs:'
Get-VMNetworkAdapterVlan -ManagementOS -ErrorAction SilentlyContinue |
    Select-Object VMNetworkAdapterName, OperationMode, AccessVlanId, SwitchName |
    Format-Table -AutoSize

Write-Host 'Network Adapters:'
Get-NetAdapter | Where-Object {
    $_.Name -eq $nicName -or $_.Name -like 'vEthernet*'
} | Select-Object Name, InterfaceDescription, Status, LinkSpeed | Format-Table -AutoSize

Write-Tip "The new vNIC appears in Windows as 'vEthernet ($vnicName)'."
Write-Tip "It needs an IP address. Configure via DHCP or static:"
Write-Host ''
Write-Host "    # DHCP:"
Write-Host "    Set-NetIPInterface -InterfaceAlias 'vEthernet ($vnicName)' -Dhcp Enabled"
Write-Host ''
Write-Host "    # Static:"
Write-Host "    New-NetIPAddress -InterfaceAlias 'vEthernet ($vnicName)' -IPAddress 192.168.x.x -PrefixLength 24"
Write-Host "    Set-DnsClientServerAddress -InterfaceAlias 'vEthernet ($vnicName)' -ServerAddresses 8.8.8.8"
Write-Host ''
Write-Info "Done. VLAN $secondVlanId added to NIC '$nicName'."
